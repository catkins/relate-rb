use magnus::prelude::*;
use magnus::{Error, RHash, Ruby};
use relate::{notifications_to_wire_json, plan_wire_json, query_stats_to_wire, value_to_cypher};

use crate::convert::{cypher_value_to_ruby, json_to_ruby};
use crate::errors::map_relate_error;

/// Convert a [`relate::QueryResult`] into a Ruby Hash consumed by `Relate::Result._from_native`.
pub fn query_result_to_ruby(ruby: &Ruby, result: relate::QueryResult) -> Result<RHash, Error> {
    let ns = result.header.namespace;

    let rb_columns = ruby.ary_new_capa(result.header.columns.len());
    for col in &result.header.columns {
        rb_columns.push(ruby.str_new(col))?;
    }

    let rb_column_types = ruby.ary_new_capa(result.header.column_types.len());
    for col_type in &result.header.column_types {
        rb_column_types.push(ruby.str_new(col_type))?;
    }

    let rb_rows = ruby.ary_new_capa(result.rows.len());
    for row in &result.rows {
        let row_hash = ruby.hash_new_capa(result.header.columns.len());
        for (col, val) in result.header.columns.iter().zip(row) {
            let rb_val = cypher_value_to_ruby(ruby, &value_to_cypher(val), ns)?;
            row_hash.aset(ruby.str_new(col), rb_val)?;
        }
        rb_rows.push(row_hash)?;
    }

    let rb_stats = stats_to_ruby(ruby, &result.stats)?;
    let notifications_wire = notifications_to_wire_json(result.notifications());
    let rb_notifications = json_to_ruby(ruby, &notifications_wire, true)?;

    let rb_plan = match plan_wire_json(&result) {
        Ok(Some(doc)) => json_to_ruby(ruby, &doc, true)?,
        Ok(None) => ruby.qnil().as_value(),
        Err(e) => return Err(map_relate_error(ruby, &e)),
    };

    let out = ruby.hash_new_capa(13);
    out.aset(ruby.to_symbol("columns"), rb_columns)?;
    out.aset(ruby.to_symbol("column_types"), rb_column_types)?;
    out.aset(ruby.to_symbol("rows"), rb_rows)?;
    out.aset(ruby.to_symbol("stats"), rb_stats)?;
    out.aset(ruby.to_symbol("namespace"), result.header.namespace.as_str())?;
    out.aset(ruby.to_symbol("query_type"), result.header.query_type.as_str())?;
    if let Some(ref bookmark) = result.bookmark {
        out.aset(ruby.to_symbol("bookmark"), bookmark.as_str())?;
    } else {
        out.aset(ruby.to_symbol("bookmark"), ruby.qnil())?;
    }
    out.aset(ruby.to_symbol("elapsed_ms"), result.elapsed_ms())?;
    out.aset(ruby.to_symbol("parse_ms"), result.parse_ms())?;
    out.aset(ruby.to_symbol("plan_ms"), result.plan_ms())?;
    out.aset(ruby.to_symbol("execute_ms"), result.execute_ms())?;
    out.aset(ruby.to_symbol("notifications"), rb_notifications)?;
    out.aset(ruby.to_symbol("plan"), rb_plan)?;
    Ok(out)
}

fn stats_to_ruby(ruby: &Ruby, stats: &relate::QueryStats) -> Result<RHash, Error> {
    let s = query_stats_to_wire(stats);
    let hash = ruby.hash_new_capa(11);
    hash.aset(ruby.to_symbol("nodes_created"), s.nodes_created as i64)?;
    hash.aset(ruby.to_symbol("nodes_deleted"), s.nodes_deleted as i64)?;
    hash.aset(
        ruby.to_symbol("relationships_created"),
        s.relationships_created as i64,
    )?;
    hash.aset(
        ruby.to_symbol("relationships_deleted"),
        s.relationships_deleted as i64,
    )?;
    hash.aset(ruby.to_symbol("properties_set"), s.properties_set as i64)?;
    hash.aset(ruby.to_symbol("labels_added"), s.labels_added as i64)?;
    hash.aset(ruby.to_symbol("labels_removed"), s.labels_removed as i64)?;
    hash.aset(ruby.to_symbol("indexes_added"), s.indexes_added as i64)?;
    hash.aset(ruby.to_symbol("indexes_removed"), s.indexes_removed as i64)?;
    hash.aset(
        ruby.to_symbol("constraints_added"),
        s.constraints_added as i64,
    )?;
    hash.aset(
        ruby.to_symbol("constraints_removed"),
        s.constraints_removed as i64,
    )?;
    Ok(hash)
}
