# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Temporal and Duration values" do
  it "round-trips Date and nanosecond-precision Time with UTC offsets" do
    Relate.connect do |conn|
      date = Date.new(2026, 12, 1)
      utc_time = Time.at(1_796_123_456, 123_456_789, :nanosecond, in: 0)
      melb_time = Time.at(1_796_123_456, 987_654_321, :nanosecond, in: 39_600)

      row = conn.query(
        "RETURN $d AS d, $u AS u, $m AS m",
        d: date,
        u: utc_time,
        m: melb_time
      ).single

      expect(row[:d]).to eq(date)
      expect(row[:u]).to be_a(Time)
      expect(row[:u]).to eq(utc_time)
      expect(row[:u].nsec).to eq(123_456_789)
      expect(row[:u].utc_offset).to eq(0)

      expect(row[:m]).to be_a(Time)
      expect(row[:m]).to eq(melb_time)
      expect(row[:m].nsec).to eq(987_654_321)
      expect(row[:m].utc_offset).to eq(39_600)
    end
  end

  it "returns Relate::Temporal for IANA-zoned datetime, localdatetime, time, and localtime and round-trips them" do
    Relate.connect do |conn|
      row = conn.query(<<~CYPHER).single
        RETURN
          datetime('2026-06-15T10:30:45.123456789+02:00[Europe/Stockholm]') AS zoned,
          localdatetime('2026-06-15T10:30:45.000000123') AS ldt,
          time('10:30:45.500+02:00') AS tm,
          localtime('10:30:45.25') AS ltm
      CYPHER

      zoned = row[:zoned]
      expect(zoned).to be_a(Relate::Temporal)
      expect(zoned.kind).to eq("datetime")
      expect(zoned.zone_name).to eq("Europe/Stockholm")
      expect(zoned.offset_seconds).to eq(7200)
      expect(zoned.nanosecond).to eq(123_456_789)
      expect(zoned.to_time.nsec).to eq(123_456_789)
      expect(zoned.to_s).to include("Europe/Stockholm")

      ldt = row[:ldt]
      expect(ldt).to be_a(Relate::Temporal)
      expect(ldt.kind).to eq("localdatetime")
      expect(ldt.offset_seconds).to be_nil
      expect(ldt.nanosecond).to eq(123)

      tm = row[:tm]
      expect(tm).to be_a(Relate::Temporal)
      expect(tm.kind).to eq("time")
      expect(tm.offset_seconds).to eq(7200)
      expect { tm.to_time }.to raise_error(TypeError)

      ltm = row[:ltm]
      expect(ltm).to be_a(Relate::Temporal)
      expect(ltm.kind).to eq("localtime")
      expect(ltm.offset_seconds).to be_nil

      # Round-trip all four back as parameters
      rt = conn.query(
        "RETURN $z AS z, $l AS l, $t AS t, $lt AS lt",
        z: zoned,
        l: ldt,
        t: tm,
        lt: ltm
      ).single
      expect(rt[:z]).to eq(zoned)
      expect(rt[:l]).to eq(ldt)
      expect(rt[:t]).to eq(tm)
      expect(rt[:lt]).to eq(ltm)
    end
  end

  it "constructs Relate::Temporal values from Ruby and binds them cleanly" do
    Relate.connect do |conn|
      dt = Relate::Temporal.datetime(
        year: 2026, month: 3, day: 15, hour: 9, minute: 30,
        offset_seconds: 39_600, zone_name: "Australia/Melbourne"
      )
      ldt = Relate::Temporal.local_datetime(year: 2026, month: 3, day: 15, hour: 9, minute: 30)
      tm = Relate::Temporal.time(hour: 14, minute: 0, second: 5, offset_seconds: -18_000)
      ltm = Relate::Temporal.local_time(hour: 8, minute: 15)

      row = conn.query(
        "RETURN $dt AS dt, $ldt AS ldt, $tm AS tm, $ltm AS ltm",
        dt: dt,
        ldt: ldt,
        tm: tm,
        ltm: ltm
      ).single
      expect(row[:dt]).to eq(dt)
      expect(row[:ldt]).to eq(ldt)
      expect(row[:tm]).to eq(tm)
      expect(row[:ltm]).to eq(ltm)
    end
  end

  it "preserves lossless Duration components and Cypher equality semantics" do
    Relate.connect do |conn|
      d1 = Relate::Duration.new(seconds: 36 * 3600)
      d2 = Relate::Duration.new(days: 1, seconds: 12 * 3600)
      expect(d1).not_to eq(d2)

      d_eq1 = Relate::Duration.new(seconds: 1, nanoseconds: 500_000_000)
      d_eq2 = Relate::Duration.new(nanoseconds: 1_500_000_000)
      expect(d_eq1).to eq(d_eq2)
      expect(d_eq1.hash).to eq(d_eq2.hash)

      dur = Relate::Duration.new(months: 14, days: 3, seconds: 45, nanoseconds: 123)
      row = conn.query("RETURN $d AS d, toString($d) AS iso", d: dur).single
      expect(row[:d]).to eq(dur)
      expect(row[:d].months).to eq(14)
      expect(row[:d].days).to eq(3)
      expect(row[:d].seconds).to eq(45)
      expect(row[:d].nanoseconds).to eq(123)
      expect(row[:d].to_s).to eq(row[:iso])
    end
  end
end
