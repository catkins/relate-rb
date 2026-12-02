# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Query parameters" do
  it "round-trips scalars, lists, nested maps, and interior NUL bytes" do
    Relate.connect do |conn|
      params = {
        nil_val: nil,
        bool_t: true,
        bool_f: false,
        int_zero: 0,
        int_min: -(2**63),
        int_max: (2**63) - 1,
        flt: 3.14159,
        str: "hello 🌍",
        nul_str: "a\0b\0c",
        list: [1, "two", [true, nil]],
        map: { first: 1, "second" => { nested: "ok" } }
      }

      row = conn.query(<<~CYPHER, params).single
        RETURN
          $nil_val AS nil_val,
          $bool_t AS bool_t,
          $bool_f AS bool_f,
          $int_zero AS int_zero,
          $int_min AS int_min,
          $int_max AS int_max,
          $flt AS flt,
          $str AS str,
          $nul_str AS nul_str,
          $list AS list,
          $map AS map
      CYPHER

      expect(row[:nil_val]).to be_nil
      expect(row[:bool_t]).to be(true)
      expect(row[:bool_f]).to be(false)
      expect(row[:int_zero]).to eq(0)
      expect(row[:int_min]).to eq(-(2**63))
      expect(row[:int_max]).to eq((2**63) - 1)
      expect(row[:flt]).to be_within(1e-9).of(3.14159)
      expect(row[:str]).to eq("hello 🌍")
      expect(row[:nul_str]).to eq("a\0b\0c")
      expect(row[:list]).to eq([1, "two", [true, nil]])
      expect(row[:map]).to eq({ "first" => 1, "second" => { "nested" => "ok" } })
      expect(row[:map].keys).to eq(%w[first second])
    end
  end

  it "round-trips NaN and Infinity floats" do
    Relate.connect do |conn|
      row = conn.query(
        "RETURN $nan AS nan_val, $pos_inf AS pos_inf, $neg_inf AS neg_inf",
        nan: Float::NAN,
        pos_inf: Float::INFINITY,
        neg_inf: -Float::INFINITY
      ).single

      expect(row[:nan_val]).to be_nan
      expect(row[:pos_inf]).to eq(Float::INFINITY)
      expect(row[:neg_inf]).to eq(-Float::INFINITY)
    end
  end

  it "rejects out-of-range 64-bit integers with DataError" do
    Relate.connect do |conn|
      expect { conn.query("RETURN $n", n: 2**63) }.to raise_error(Relate::DataError, /64-bit/)
      expect { conn.query("RETURN $n", n: -(2**63) - 1) }.to raise_error(Relate::DataError, /64-bit/)
    end
  end

  it "rejects non-Hash params and non-String/Symbol keys with ParameterError" do
    Relate.connect do |conn|
      expect { conn.query("RETURN 1", [1, 2]) }.to raise_error(Relate::ParameterError, /Hash/)
      expect { conn.query("RETURN $x", { 123 => "bad" }) }.to raise_error(Relate::ParameterError, /String or Symbol/)
      expect { conn.query("RETURN $m", m: { 123 => "bad" }) }.to raise_error(Relate::ParameterError, /String or Symbol/)
    end
  end

  it "rejects unsupported Ruby objects and invalid UTF-8 strings" do
    Relate.connect do |conn|
      expect { conn.query("RETURN $x", x: Object.new) }.to raise_error(Relate::ParameterError, /Object/)
      expect { conn.query("RETURN $x", x: :sym) }.to raise_error(Relate::ParameterError, /Symbol/)
      expect { conn.query("RETURN $x", x: "\xFF\xFE".b) }.to raise_error(Relate::DataError, /UTF-8/)
    end
  end

  it "rejects cyclic Arrays and Hashes and excessive nesting depth with DataError" do
    Relate.connect do |conn|
      cyclic_array = []
      cyclic_array << cyclic_array
      expect { conn.query("RETURN $a", a: cyclic_array) }.to raise_error(Relate::DataError, /cycle/)

      cyclic_hash = {}
      cyclic_hash["self"] = cyclic_hash
      expect { conn.query("RETURN $h", h: cyclic_hash) }.to raise_error(Relate::DataError, /cycle/)

      deep = 1
      140.times { deep = [deep] }
      expect { conn.query("RETURN $d", d: deep) }.to raise_error(Relate::DataError, /maximum depth/)
    end
  end
end
