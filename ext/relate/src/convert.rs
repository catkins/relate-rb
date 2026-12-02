use std::collections::HashMap;

use chrono::{Datelike, FixedOffset, NaiveDate, NaiveDateTime, NaiveTime, TimeZone, Timelike};
use indexmap::IndexMap;
use magnus::prelude::*;
use magnus::r_hash::ForEach;
use magnus::value::ReprValue;
use magnus::{Error, Float, Integer, KwArgs, RArray, RClass, RHash, RModule, RString, Ruby, Symbol, Value};
use relate::{node_element_id, rel_element_id, Namespace};
use relate_core::temporal::zone_region;
use relate_model::value::{IsoDuration, PointValue, VectorCoordKind};
use relate_model::{CypherValue, VectorCoords};

use crate::errors::{argument_error, data_error, internal_error, parameter_error};
use crate::walk::Walk;

// ============================================================
// CypherValue -> Ruby
// ============================================================

pub fn cypher_value_to_ruby(ruby: &Ruby, val: &CypherValue, ns: Namespace) -> Result<Value, Error> {
    match val {
        CypherValue::Null => Ok(ruby.qnil().as_value()),
        CypherValue::Bool(b) => Ok(ruby.into_value(*b)),
        CypherValue::Int(i) => Ok(ruby.into_value(*i)),
        CypherValue::Float(f) => Ok(ruby.into_value(*f)),
        CypherValue::Str(s) => Ok(ruby.str_new(s).as_value()),
        CypherValue::List(items) => {
            let ary = ruby.ary_new_capa(items.len());
            for item in items {
                ary.push(cypher_value_to_ruby(ruby, item, ns)?)?;
            }
            Ok(ary.as_value())
        }
        CypherValue::Map(map) => Ok(properties_to_ruby(ruby, map, ns)?.as_value()),
        CypherValue::Node {
            id,
            labels,
            properties,
        } => make_node(ruby, *id, labels, properties, ns),
        CypherValue::Relationship {
            id,
            start_id,
            end_id,
            rel_type,
            properties,
        } => make_relationship(ruby, *id, *start_id, *end_id, rel_type, properties, ns),
        CypherValue::Path {
            nodes,
            relationships,
        } => make_path(ruby, nodes, relationships, ns),
        CypherValue::Date(d) => make_ruby_date(ruby, d),
        CypherValue::Time(t, off) => make_temporal_time(ruby, t, off, val),
        CypherValue::DateTime(dt, zone) => {
            if zone_region(zone.as_deref()).is_none() {
                make_ruby_time(ruby, dt)
            } else {
                make_temporal_datetime(ruby, dt, zone.as_deref(), val)
            }
        }
        CypherValue::LocalDateTime(ndt) => make_temporal_local_datetime(ruby, ndt, val),
        CypherValue::Duration(dur) => make_duration(ruby, dur),
        CypherValue::Point(p) => make_point(ruby, p),
        CypherValue::Vector { coord, coords } => make_vector(ruby, *coord, coords, val),
        CypherValue::Geometry(_) => {
            let wire = relate_model::wire::value_to_wire_json(val);
            json_to_ruby(ruby, &wire, false)
        }
    }
}

pub fn properties_to_ruby(
    ruby: &Ruby,
    properties: &IndexMap<String, CypherValue>,
    ns: Namespace,
) -> Result<RHash, Error> {
    let hash = ruby.hash_new_capa(properties.len());
    for (k, v) in properties {
        hash.aset(ruby.str_new(k), cypher_value_to_ruby(ruby, v, ns)?)?;
    }
    Ok(hash)
}

fn relate_class(ruby: &Ruby, name: &str) -> Result<RClass, Error> {
    let module: RModule = ruby.class_object().const_get("Relate")?;
    module.const_get(name)
}

fn element_id_or_err(ruby: &Ruby, id: Option<String>) -> Result<String, Error> {
    id.ok_or_else(|| internal_error(ruby, "elements of this namespace have no element ids"))
}

fn make_node(
    ruby: &Ruby,
    id: i64,
    labels: &[String],
    properties: &IndexMap<String, CypherValue>,
    ns: Namespace,
) -> Result<Value, Error> {
    let cls = relate_class(ruby, "Node")?;
    let element_id = element_id_or_err(ruby, node_element_id(id, ns))?;
    let rb_labels = ruby.ary_new_capa(labels.len());
    for label in labels {
        rb_labels.push(ruby.str_new(label))?;
    }
    let rb_props = properties_to_ruby(ruby, properties, ns)?;
    let kwargs = ruby.hash_new_capa(4);
    kwargs.aset(ruby.to_symbol("id"), id)?;
    kwargs.aset(ruby.to_symbol("element_id"), element_id)?;
    kwargs.aset(ruby.to_symbol("labels"), rb_labels)?;
    kwargs.aset(ruby.to_symbol("properties"), rb_props)?;
    cls.funcall("new", (KwArgs(kwargs),))
}

fn make_relationship(
    ruby: &Ruby,
    id: i64,
    start_id: i64,
    end_id: i64,
    rel_type: &str,
    properties: &IndexMap<String, CypherValue>,
    ns: Namespace,
) -> Result<Value, Error> {
    let cls = relate_class(ruby, "Relationship")?;
    let element_id = element_id_or_err(ruby, rel_element_id(id, ns))?;
    let start_element_id = element_id_or_err(ruby, node_element_id(start_id, ns))?;
    let end_element_id = element_id_or_err(ruby, node_element_id(end_id, ns))?;
    let rb_props = properties_to_ruby(ruby, properties, ns)?;
    let kwargs = ruby.hash_new_capa(8);
    kwargs.aset(ruby.to_symbol("id"), id)?;
    kwargs.aset(ruby.to_symbol("element_id"), element_id)?;
    kwargs.aset(ruby.to_symbol("type"), rel_type)?;
    kwargs.aset(ruby.to_symbol("start_node"), start_id)?;
    kwargs.aset(ruby.to_symbol("end_node"), end_id)?;
    kwargs.aset(ruby.to_symbol("start_node_element_id"), start_element_id)?;
    kwargs.aset(ruby.to_symbol("end_node_element_id"), end_element_id)?;
    kwargs.aset(ruby.to_symbol("properties"), rb_props)?;
    cls.funcall("new", (KwArgs(kwargs),))
}

fn make_path(
    ruby: &Ruby,
    nodes: &[CypherValue],
    relationships: &[CypherValue],
    ns: Namespace,
) -> Result<Value, Error> {
    if nodes.len() != relationships.len() + 1 {
        return Err(internal_error(
            ruby,
            &format!(
                "malformed path: {} nodes, {} relationships",
                nodes.len(),
                relationships.len()
            ),
        ));
    }
    let rb_nodes = ruby.ary_new_capa(nodes.len());
    for n in nodes {
        match n {
            CypherValue::Node {
                id,
                labels,
                properties,
            } => rb_nodes.push(make_node(ruby, *id, labels, properties, ns)?)?,
            _ => {
                return Err(internal_error(
                    ruby,
                    "path element expected to be a node was not a node",
                ))
            }
        }
    }
    let rb_rels = ruby.ary_new_capa(relationships.len());
    for r in relationships {
        match r {
            CypherValue::Relationship {
                id,
                start_id,
                end_id,
                rel_type,
                properties,
            } => rb_rels.push(make_relationship(
                ruby, *id, *start_id, *end_id, rel_type, properties, ns,
            )?)?,
            _ => {
                return Err(internal_error(
                    ruby,
                    "path element expected to be a relationship was not a relationship",
                ))
            }
        }
    }
    let cls = relate_class(ruby, "Path")?;
    let kwargs = ruby.hash_new_capa(2);
    kwargs.aset(ruby.to_symbol("nodes"), rb_nodes)?;
    kwargs.aset(ruby.to_symbol("relationships"), rb_rels)?;
    cls.funcall("new", (KwArgs(kwargs),))
}

fn make_point(ruby: &Ruby, p: &PointValue) -> Result<Value, Error> {
    let cls = relate_class(ruby, "Point")?;
    let crs = relate_model::wire::crs_name(p.srid);
    let kwargs = ruby.hash_new_capa(5);
    kwargs.aset(ruby.to_symbol("srid"), p.srid)?;
    kwargs.aset(ruby.to_symbol("x"), p.x)?;
    kwargs.aset(ruby.to_symbol("y"), p.y)?;
    if let Some(z) = p.z {
        kwargs.aset(ruby.to_symbol("z"), z)?;
    }
    kwargs.aset(ruby.to_symbol("crs"), crs)?;
    cls.funcall("new", (KwArgs(kwargs),))
}

fn make_ruby_date(ruby: &Ruby, d: &NaiveDate) -> Result<Value, Error> {
    let date_cls: RClass = ruby.class_object().const_get("Date")?;
    date_cls.funcall("new", (d.year(), d.month(), d.day()))
}

fn make_ruby_time(ruby: &Ruby, dt: &chrono::DateTime<FixedOffset>) -> Result<Value, Error> {
    let time_cls: RClass = ruby.class_time();
    let offset = dt.offset().local_minus_utc();
    let kwargs = ruby.hash_new_capa(1);
    kwargs.aset(ruby.to_symbol("in"), offset)?;
    time_cls.funcall(
        "at",
        (
            dt.timestamp(),
            dt.timestamp_subsec_nanos(),
            ruby.to_symbol("nanosecond"),
            KwArgs(kwargs),
        ),
    )
}

fn temporal_render(ruby: &Ruby, val: &CypherValue) -> Result<(String, &'static str), Error> {
    match relate::cypher_to_value(val) {
        relate::Value::Temporal(t) => Ok((t.iso_string(), t.kind_name())),
        _ => Err(internal_error(
            ruby,
            "temporal value expected to convert back to a temporal engine value",
        )),
    }
}

fn make_temporal_datetime(
    ruby: &Ruby,
    dt: &chrono::DateTime<FixedOffset>,
    zone: Option<&str>,
    val: &CypherValue,
) -> Result<Value, Error> {
    let (text, kind) = temporal_render(ruby, val)?;
    let cls = relate_class(ruby, "Temporal")?;
    let kwargs = ruby.hash_new_capa(11);
    kwargs.aset(ruby.to_symbol("kind"), kind)?;
    kwargs.aset(ruby.to_symbol("text"), text)?;
    kwargs.aset(ruby.to_symbol("year"), dt.year())?;
    kwargs.aset(ruby.to_symbol("month"), dt.month())?;
    kwargs.aset(ruby.to_symbol("day"), dt.day())?;
    kwargs.aset(ruby.to_symbol("hour"), dt.hour())?;
    kwargs.aset(ruby.to_symbol("minute"), dt.minute())?;
    kwargs.aset(ruby.to_symbol("second"), dt.second())?;
    kwargs.aset(ruby.to_symbol("nanosecond"), dt.nanosecond())?;
    kwargs.aset(ruby.to_symbol("offset_seconds"), dt.offset().local_minus_utc())?;
    if let Some(z) = zone_region(zone) {
        kwargs.aset(ruby.to_symbol("zone_name"), z)?;
    }
    cls.funcall("_from_native", (KwArgs(kwargs),))
}

fn make_temporal_local_datetime(
    ruby: &Ruby,
    ndt: &NaiveDateTime,
    val: &CypherValue,
) -> Result<Value, Error> {
    let (text, kind) = temporal_render(ruby, val)?;
    let cls = relate_class(ruby, "Temporal")?;
    let kwargs = ruby.hash_new_capa(9);
    kwargs.aset(ruby.to_symbol("kind"), kind)?;
    kwargs.aset(ruby.to_symbol("text"), text)?;
    kwargs.aset(ruby.to_symbol("year"), ndt.year())?;
    kwargs.aset(ruby.to_symbol("month"), ndt.month())?;
    kwargs.aset(ruby.to_symbol("day"), ndt.day())?;
    kwargs.aset(ruby.to_symbol("hour"), ndt.hour())?;
    kwargs.aset(ruby.to_symbol("minute"), ndt.minute())?;
    kwargs.aset(ruby.to_symbol("second"), ndt.second())?;
    kwargs.aset(ruby.to_symbol("nanosecond"), ndt.nanosecond())?;
    cls.funcall("_from_native", (KwArgs(kwargs),))
}

fn make_temporal_time(
    ruby: &Ruby,
    t: &NaiveTime,
    off: &Option<FixedOffset>,
    val: &CypherValue,
) -> Result<Value, Error> {
    let (text, kind) = temporal_render(ruby, val)?;
    let cls = relate_class(ruby, "Temporal")?;
    let kwargs = ruby.hash_new_capa(7);
    kwargs.aset(ruby.to_symbol("kind"), kind)?;
    kwargs.aset(ruby.to_symbol("text"), text)?;
    kwargs.aset(ruby.to_symbol("hour"), t.hour())?;
    kwargs.aset(ruby.to_symbol("minute"), t.minute())?;
    kwargs.aset(ruby.to_symbol("second"), t.second())?;
    kwargs.aset(ruby.to_symbol("nanosecond"), t.nanosecond())?;
    if let Some(o) = off {
        kwargs.aset(ruby.to_symbol("offset_seconds"), o.local_minus_utc())?;
    }
    cls.funcall("_from_native", (KwArgs(kwargs),))
}

fn make_duration(ruby: &Ruby, dur: &IsoDuration) -> Result<Value, Error> {
    let cls = relate_class(ruby, "Duration")?;
    let kwargs = ruby.hash_new_capa(5);
    kwargs.aset(ruby.to_symbol("months"), dur.months)?;
    kwargs.aset(ruby.to_symbol("days"), dur.days)?;
    kwargs.aset(ruby.to_symbol("seconds"), dur.seconds)?;
    kwargs.aset(ruby.to_symbol("nanoseconds"), dur.nanoseconds)?;
    kwargs.aset(ruby.to_symbol("text"), dur.to_string())?;
    cls.funcall("_from_native", (KwArgs(kwargs),))
}

fn make_vector(
    ruby: &Ruby,
    coord: VectorCoordKind,
    coords: &VectorCoords,
    val: &CypherValue,
) -> Result<Value, Error> {
    let cls = relate_class(ruby, "Vector")?;
    let ary = match coords {
        VectorCoords::Int(xs) => {
            let a = ruby.ary_new_capa(xs.len());
            for &x in xs.iter() {
                a.push(x)?;
            }
            a
        }
        VectorCoords::F32(xs) => {
            let a = ruby.ary_new_capa(xs.len());
            for &x in xs.iter() {
                a.push(f64::from(x))?;
            }
            a
        }
        VectorCoords::F64(xs) => {
            let a = ruby.ary_new_capa(xs.len());
            for &x in xs.iter() {
                a.push(x)?;
            }
            a
        }
    };
    let kwargs = ruby.hash_new_capa(3);
    kwargs.aset(ruby.to_symbol("coordinate_type"), coord.canonical_name())?;
    kwargs.aset(ruby.to_symbol("values"), ary)?;
    kwargs.aset(ruby.to_symbol("text"), val.to_string())?;
    cls.funcall("_from_native", (KwArgs(kwargs),))
}

/// Convert a `serde_json::Value` to Ruby objects. When `symbolize_keys` is true,
/// JSON object keys become Ruby Symbols (used for fixed-schema metadata like
/// notifications and plan documents).
pub fn json_to_ruby(
    ruby: &Ruby,
    v: &serde_json::Value,
    symbolize_keys: bool,
) -> Result<Value, Error> {
    use serde_json::Value as J;
    match v {
        J::Null => Ok(ruby.qnil().as_value()),
        J::Bool(b) => Ok(ruby.into_value(*b)),
        J::Number(n) => {
            if let Some(i) = n.as_i64() {
                Ok(ruby.into_value(i))
            } else if let Some(u) = n.as_u64() {
                Ok(ruby.into_value(u))
            } else {
                Ok(ruby.into_value(n.as_f64().unwrap_or(f64::NAN)))
            }
        }
        J::String(s) => Ok(ruby.str_new(s).as_value()),
        J::Array(items) => {
            let ary = ruby.ary_new_capa(items.len());
            for item in items {
                ary.push(json_to_ruby(ruby, item, symbolize_keys)?)?;
            }
            Ok(ary.as_value())
        }
        J::Object(map) => {
            let hash = ruby.hash_new_capa(map.len());
            for (k, val) in map {
                let rb_val = json_to_ruby(ruby, val, symbolize_keys)?;
                if symbolize_keys {
                    hash.aset(ruby.to_symbol(k), rb_val)?;
                } else {
                    hash.aset(ruby.str_new(k), rb_val)?;
                }
            }
            Ok(hash.as_value())
        }
    }
}

// ============================================================
// Ruby -> CypherValue (parameters)
// ============================================================

pub fn optional_params_to_cypher(
    ruby: &Ruby,
    params: Option<Value>,
) -> Result<HashMap<String, CypherValue>, Error> {
    let Some(val) = params else {
        return Ok(HashMap::new());
    };
    if val.is_nil() {
        return Ok(HashMap::new());
    }
    let hash = RHash::from_value(val).ok_or_else(|| {
        parameter_error(
            ruby,
            &format!(
                "query parameters must be a Hash mapping string or symbol keys to values, got {}",
                ruby_class_name(val)
            ),
        )
    })?;

    let mut out = HashMap::new();
    let mut walk = Walk::new();
    hash.foreach(|k: Value, v: Value| {
        let key = extract_param_key(ruby, k, "query parameter")?;
        let cv = ruby_to_cypher_value_at(ruby, v, &mut walk)?;
        out.insert(key, cv);
        Ok(ForEach::Continue)
    })?;
    Ok(out)
}

fn ruby_class_name(val: Value) -> String {
    // SAFETY: No Ruby code or GC runs before `into_owned()` copies the bytes.
    unsafe { val.class().name().into_owned() }
}

fn extract_param_key(ruby: &Ruby, key: Value, context: &str) -> Result<String, Error> {
    if let Some(s) = RString::from_value(key) {
        return rstring_to_utf8(ruby, s);
    }
    if let Some(sym) = Symbol::from_value(key) {
        return Ok(sym.name()?.into_owned());
    }
    Err(parameter_error(
        ruby,
        &format!(
            "{context} keys must be String or Symbol, got {}",
            ruby_class_name(key)
        ),
    ))
}

fn rstring_to_utf8(ruby: &Ruby, s: RString) -> Result<String, Error> {
    // SAFETY: We do not call back into Ruby while borrowing the slice.
    let bytes = unsafe { s.as_slice() };
    std::str::from_utf8(bytes)
        .map(ToOwned::to_owned)
        .map_err(|_| data_error(ruby, "string parameter is not valid UTF-8"))
}

fn ruby_to_cypher_value_at(
    ruby: &Ruby,
    val: Value,
    walk: &mut Walk,
) -> Result<CypherValue, Error> {
    if val.is_nil() {
        return Ok(CypherValue::Null);
    }
    if val.is_kind_of(ruby.class_true_class()) {
        return Ok(CypherValue::Bool(true));
    }
    if val.is_kind_of(ruby.class_false_class()) {
        return Ok(CypherValue::Bool(false));
    }
    if let Some(int) = Integer::from_value(val) {
        let v = int.to_i64().map_err(|_| {
            data_error(
                ruby,
                "integer parameter is out of range for a 64-bit Relate integer",
            )
        })?;
        return Ok(CypherValue::Int(v));
    }
    if let Some(flt) = Float::from_value(val) {
        return Ok(CypherValue::Float(flt.to_f64()));
    }
    if let Some(s) = RString::from_value(val) {
        return Ok(CypherValue::Str(rstring_to_utf8(ruby, s)?));
    }
    if let Some(ary) = RArray::from_value(val) {
        return walk.enter(ruby, val, |walk| {
            let mut items = Vec::with_capacity(ary.len());
            for item in ary.into_iter() {
                items.push(ruby_to_cypher_value_at(ruby, item, walk)?);
            }
            Ok(CypherValue::List(items))
        });
    }
    if let Some(hash) = RHash::from_value(val) {
        return walk.enter(ruby, val, |walk| {
            let mut map = IndexMap::new();
            hash.foreach(|k: Value, v: Value| {
                let key = extract_param_key(ruby, k, "map")?;
                let cv = ruby_to_cypher_value_at(ruby, v, walk)?;
                map.insert(key, cv);
                Ok(ForEach::Continue)
            })?;
            Ok(CypherValue::Map(map))
        });
    }

    // Relate value classes
    if let Ok(cls) = relate_class(ruby, "Point") {
        if val.is_kind_of(cls) {
            let srid: i32 = val.funcall("srid", ())?;
            let x: f64 = val.funcall("x", ())?;
            let y: f64 = val.funcall("y", ())?;
            let z: Option<f64> = val.funcall("z", ())?;
            return Ok(CypherValue::Point(PointValue { srid, x, y, z }));
        }
    }
    if let Ok(cls) = relate_class(ruby, "Duration") {
        if val.is_kind_of(cls) {
            let months: i64 = val.funcall("months", ())?;
            let days: i64 = val.funcall("days", ())?;
            let seconds: i64 = val.funcall("seconds", ())?;
            let nanoseconds: i64 = val.funcall("nanoseconds", ())?;
            return Ok(CypherValue::Duration(IsoDuration::new(
                months,
                days,
                seconds,
                nanoseconds,
            )));
        }
    }
    if let Ok(cls) = relate_class(ruby, "Temporal") {
        if val.is_kind_of(cls) {
            return ruby_temporal_to_cypher(ruby, val);
        }
    }
    if let Ok(cls) = relate_class(ruby, "Vector") {
        if val.is_kind_of(cls) {
            let coord_name: String = val.funcall("coordinate_type", ())?;
            let values: RArray = val.funcall("values", ())?;
            return build_cypher_vector(ruby, &coord_name, values);
        }
    }

    // Ruby stdlib Time / DateTime / Date
    if val.is_kind_of(ruby.class_time()) {
        return ruby_time_to_cypher(ruby, val);
    }
    if let Ok(dt_cls) = ruby.class_object().const_get::<_, RClass>("DateTime") {
        if val.is_kind_of(dt_cls) {
            let time_val: Value = val.funcall("to_time", ())?;
            return ruby_time_to_cypher(ruby, time_val);
        }
    }
    if let Ok(date_cls) = ruby.class_object().const_get::<_, RClass>("Date") {
        if val.is_kind_of(date_cls) {
            let year: i32 = val.funcall("year", ())?;
            let month: u32 = val.funcall("month", ())?;
            let day: u32 = val.funcall("day", ())?;
            let d = NaiveDate::from_ymd_opt(year, month, day)
                .ok_or_else(|| data_error(ruby, "date parameter out of range"))?;
            return Ok(CypherValue::Date(d));
        }
    }

    Err(parameter_error(
        ruby,
        &format!(
            "cannot convert Ruby object of type {} to a Relate graph value",
            ruby_class_name(val)
        ),
    ))
}

fn ruby_time_to_cypher(ruby: &Ruby, val: Value) -> Result<CypherValue, Error> {
    let year: i32 = val.funcall("year", ())?;
    let month: u32 = val.funcall("month", ())?;
    let day: u32 = val.funcall("day", ())?;
    let hour: u32 = val.funcall("hour", ())?;
    let minute: u32 = val.funcall("min", ())?;
    let second: u32 = val.funcall("sec", ())?;
    let nsec: u32 = val.funcall("nsec", ())?;
    let offset_secs: i32 = val.funcall("utc_offset", ())?;

    let ndt = NaiveDate::from_ymd_opt(year, month, day)
        .and_then(|d| d.and_hms_nano_opt(hour, minute, second, nsec))
        .ok_or_else(|| data_error(ruby, "Time parameter is out of range"))?;
    let offset = FixedOffset::east_opt(offset_secs)
        .ok_or_else(|| data_error(ruby, "Time UTC offset is out of range"))?;
    let dt = offset
        .from_local_datetime(&ndt)
        .single()
        .ok_or_else(|| data_error(ruby, "ambiguous Time parameter"))?;
    Ok(CypherValue::DateTime(dt, None))
}

fn ruby_temporal_to_cypher(ruby: &Ruby, val: Value) -> Result<CypherValue, Error> {
    let kind: String = val.funcall("kind", ())?;
    let year: Option<i32> = val.funcall("year", ())?;
    let month: Option<u32> = val.funcall("month", ())?;
    let day: Option<u32> = val.funcall("day", ())?;
    let hour: u32 = val.funcall("hour", ())?;
    let minute: u32 = val.funcall("minute", ())?;
    let second: u32 = val.funcall("second", ())?;
    let nsec: u32 = val.funcall("nanosecond", ())?;
    let offset_secs: Option<i32> = val.funcall("offset_seconds", ())?;
    let zone_name: Option<String> = val.funcall("zone_name", ())?;

    temporal_parts_to_cypher(
        ruby,
        &kind,
        year,
        month,
        day,
        hour,
        minute,
        second,
        nsec,
        offset_secs,
        zone_name,
    )
}

#[allow(clippy::too_many_arguments)]
pub fn temporal_parts_to_cypher(
    ruby: &Ruby,
    kind: &str,
    year: Option<i32>,
    month: Option<u32>,
    day: Option<u32>,
    hour: u32,
    minute: u32,
    second: u32,
    nanosecond: u32,
    offset_seconds: Option<i32>,
    zone_name: Option<String>,
) -> Result<CypherValue, Error> {
    match kind {
        "datetime" => {
            let (y, mo, d) = match (year, month, day) {
                (Some(y), Some(mo), Some(d)) => (y, mo, d),
                _ => {
                    return Err(argument_error(
                        ruby,
                        "datetime requires year, month, and day",
                    ))
                }
            };
            let ndt = NaiveDate::from_ymd_opt(y, mo, d)
                .and_then(|date| date.and_hms_nano_opt(hour, minute, second, nanosecond))
                .ok_or_else(|| argument_error(ruby, "datetime components are out of range"))?;
            let off = FixedOffset::east_opt(offset_seconds.unwrap_or(0))
                .ok_or_else(|| argument_error(ruby, "datetime UTC offset is out of range"))?;
            let dt = off
                .from_local_datetime(&ndt)
                .single()
                .ok_or_else(|| argument_error(ruby, "ambiguous datetime value"))?;
            Ok(CypherValue::DateTime(dt, zone_name))
        }
        "localdatetime" => {
            let (y, mo, d) = match (year, month, day) {
                (Some(y), Some(mo), Some(d)) => (y, mo, d),
                _ => {
                    return Err(argument_error(
                        ruby,
                        "localdatetime requires year, month, and day",
                    ))
                }
            };
            let ndt = NaiveDate::from_ymd_opt(y, mo, d)
                .and_then(|date| date.and_hms_nano_opt(hour, minute, second, nanosecond))
                .ok_or_else(|| argument_error(ruby, "localdatetime components are out of range"))?;
            Ok(CypherValue::LocalDateTime(ndt))
        }
        "time" => {
            let t = NaiveTime::from_hms_nano_opt(hour, minute, second, nanosecond)
                .ok_or_else(|| argument_error(ruby, "time components are out of range"))?;
            let off = match offset_seconds {
                Some(s) => Some(
                    FixedOffset::east_opt(s)
                        .ok_or_else(|| argument_error(ruby, "time UTC offset is out of range"))?,
                ),
                None => Some(FixedOffset::east_opt(0).expect("UTC offset 0 is valid")),
            };
            Ok(CypherValue::Time(t, off))
        }
        "localtime" => {
            let t = NaiveTime::from_hms_nano_opt(hour, minute, second, nanosecond)
                .ok_or_else(|| argument_error(ruby, "localtime components are out of range"))?;
            Ok(CypherValue::Time(t, None))
        }
        other => Err(argument_error(
            ruby,
            &format!(
                "invalid temporal kind {other:?} (expected datetime, localdatetime, time, or localtime)"
            ),
        )),
    }
}

pub fn build_cypher_vector(
    ruby: &Ruby,
    coord_name: &str,
    values: RArray,
) -> Result<CypherValue, Error> {
    let upper = coord_name.trim().to_ascii_uppercase();
    let kind = VectorCoordKind::from_alias(&upper).ok_or_else(|| {
        argument_error(
            ruby,
            &format!(
                "invalid vector coordinate_type {coord_name:?} (expected FLOAT32, FLOAT, FLOAT16, BFLOAT16, INTEGER8, INTEGER16, INTEGER32, or INTEGER)"
            ),
        )
    })?;

    let mut cypher_vals = Vec::with_capacity(values.len());
    for item in values.into_iter() {
        if let Some(int) = Integer::from_value(item) {
            let i = int.to_i64().map_err(|_| {
                data_error(ruby, "vector coordinate integer is out of 64-bit range")
            })?;
            cypher_vals.push(CypherValue::Int(i));
        } else if let Some(flt) = Float::from_value(item) {
            cypher_vals.push(CypherValue::Float(flt.to_f64()));
        } else {
            return Err(argument_error(
                ruby,
                &format!(
                    "vector coordinates must be Integer or Float, got {}",
                    ruby_class_name(item)
                ),
            ));
        }
    }

    let coords = VectorCoords::from_cypher_values(kind, &cypher_vals).ok_or_else(|| {
        data_error(
            ruby,
            &format!(
                "vector coordinate is invalid, out of range, or not exactly representable as {}",
                kind.canonical_name()
            ),
        )
    })?;
    Ok(CypherValue::vector(kind, coords))
}

// ============================================================
// Native formatting / validation helpers called by Ruby classes
// ============================================================

pub fn format_duration(months: i64, days: i64, seconds: i64, nanoseconds: i64) -> String {
    IsoDuration::new(months, days, seconds, nanoseconds).to_string()
}

pub fn crs_name(srid: i32) -> String {
    relate_model::wire::crs_name(srid).to_string()
}

pub fn format_temporal(ruby: &Ruby, kwargs: RHash) -> Result<RHash, Error> {
    let kind: String = get_required_sym(ruby, &kwargs, "kind")?;
    let year: Option<i32> = get_optional_sym(ruby, &kwargs, "year")?;
    let month: Option<u32> = get_optional_sym(ruby, &kwargs, "month")?;
    let day: Option<u32> = get_optional_sym(ruby, &kwargs, "day")?;
    let hour: u32 = get_optional_sym(ruby, &kwargs, "hour")?.unwrap_or(0);
    let minute: u32 = get_optional_sym(ruby, &kwargs, "minute")?.unwrap_or(0);
    let second: u32 = get_optional_sym(ruby, &kwargs, "second")?.unwrap_or(0);
    let nanosecond: u32 = get_optional_sym(ruby, &kwargs, "nanosecond")?.unwrap_or(0);
    let offset_seconds: Option<i32> = get_optional_sym(ruby, &kwargs, "offset_seconds")?;
    let zone_name: Option<String> = get_optional_sym(ruby, &kwargs, "zone_name")?;

    let cv = temporal_parts_to_cypher(
        ruby,
        &kind,
        year,
        month,
        day,
        hour,
        minute,
        second,
        nanosecond,
        offset_seconds,
        zone_name.clone(),
    )?;
    let (text, canonical_kind) = temporal_render(ruby, &cv)?;
    let out = ruby.hash_new_capa(4);
    out.aset(ruby.to_symbol("kind"), canonical_kind)?;
    out.aset(ruby.to_symbol("text"), text)?;
    if let Some(z) = zone_region(zone_name.as_deref()) {
        out.aset(ruby.to_symbol("zone_name"), z)?;
    }
    if let Some(off) = offset_seconds {
        out.aset(ruby.to_symbol("offset_seconds"), off)?;
    } else if canonical_kind == "datetime" || canonical_kind == "time" {
        out.aset(ruby.to_symbol("offset_seconds"), 0i32)?;
    }
    Ok(out)
}

pub fn validate_vector(ruby: &Ruby, coord_name: String, values: RArray) -> Result<RHash, Error> {
    let cv = build_cypher_vector(ruby, &coord_name, values)?;
    let (coord, coords) = match &cv {
        CypherValue::Vector { coord, coords } => (*coord, coords),
        _ => unreachable!("build_cypher_vector always returns CypherValue::Vector"),
    };
    let ary = match coords {
        VectorCoords::Int(xs) => {
            let a = ruby.ary_new_capa(xs.len());
            for &x in xs.iter() {
                a.push(x)?;
            }
            a
        }
        VectorCoords::F32(xs) => {
            let a = ruby.ary_new_capa(xs.len());
            for &x in xs.iter() {
                a.push(f64::from(x))?;
            }
            a
        }
        VectorCoords::F64(xs) => {
            let a = ruby.ary_new_capa(xs.len());
            for &x in xs.iter() {
                a.push(x)?;
            }
            a
        }
    };
    let out = ruby.hash_new_capa(3);
    out.aset(ruby.to_symbol("coordinate_type"), coord.canonical_name())?;
    out.aset(ruby.to_symbol("values"), ary)?;
    out.aset(ruby.to_symbol("text"), cv.to_string())?;
    Ok(out)
}

pub fn get_optional_sym<T: magnus::TryConvert>(
    ruby: &Ruby,
    kwargs: &RHash,
    name: &str,
) -> Result<Option<T>, Error> {
    match kwargs.get(ruby.to_symbol(name)) {
        Some(v) if !v.is_nil() => T::try_convert(v).map(Some),
        _ => Ok(None),
    }
}

fn get_required_sym<T: magnus::TryConvert>(
    ruby: &Ruby,
    kwargs: &RHash,
    name: &str,
) -> Result<T, Error> {
    get_optional_sym(ruby, kwargs, name)?
        .ok_or_else(|| argument_error(ruby, &format!("missing required keyword: {name}")))
}
