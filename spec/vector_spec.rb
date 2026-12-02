# frozen_string_literal: true

require "spec_helper"

RSpec.describe Relate::Vector do
  it "round-trips float and integer vectors and supports vector similarity search" do
    Relate.connect do |conn|
      v_f64 = described_class.new("FLOAT", [0.1, 0.8, 0.3, 0.5])
      v_f32 = described_class.new("FLOAT32", [0.5, 0.25, 0.75, 1.0])
      v_i8 = described_class.new("INT8", [1, -2, 3, 4])

      expect(v_f64.coordinate_type).to eq("FLOAT")
      expect(v_f64.dimension).to eq(4)
      expect(v_f32.coordinate_type).to eq("FLOAT32")
      expect(v_i8.coordinate_type).to eq("INTEGER8")
      expect(v_i8.values).to eq([1, -2, 3, 4])

      row = conn.query("RETURN $vf64 AS vf64, $vf32 AS vf32, $vi AS vi", vf64: v_f64, vf32: v_f32, vi: v_i8).single
      expect(row[:vf64]).to eq(v_f64)
      expect(row[:vf32]).to eq(v_f32)
      expect(row[:vi]).to eq(v_i8)

      # Cypher-constructed FLOAT32 vectors round-trip losslessly back as parameters
      cypher_f32 = conn.query("RETURN vector([0.1, 0.8, 0.3, 0.5], 4, FLOAT32) AS v").single[:v]
      expect(cypher_f32).to be_a(described_class)
      expect(cypher_f32.coordinate_type).to eq("FLOAT32")
      expect(conn.query("RETURN $v AS v", v: cypher_f32).single[:v]).to eq(cypher_f32)

      # End-to-end vector index query
      conn.query("CREATE (:Doc {title: 'Graphs', emb: $v})", v: described_class.new("FLOAT", [0.1, 0.9, 0.2, 0.5]))
      conn.query("CREATE (:Doc {title: 'SQL', emb: $v})", v: described_class.new("FLOAT", [0.9, 0.1, 0.4, 0.1]))
      conn.query(<<~CYPHER)
        CREATE VECTOR INDEX doc_emb FOR (d:Doc) ON (d.emb)
        OPTIONS {indexConfig: {`vector.dimensions`: 4, `vector.similarity_function`: 'cosine'}}
      CYPHER

      matches = conn.query(<<~CYPHER, q: described_class.new("FLOAT", [0.1, 0.95, 0.2, 0.5]))
        CALL db.index.vector.queryNodes('doc_emb', 2, $q)
        YIELD node, score
        RETURN node.title AS title, score
        ORDER BY score DESC
      CYPHER

      expect(matches.map { |r| r[:title] }).to eq(%w[Graphs SQL])
      expect(matches.first[:score]).to be > matches.rows.last[:score]
    end
  end

  it "rejects unknown coordinate types, non-exact FLOAT32 values, and out-of-range coordinates" do
    expect { described_class.new("BADTYPE", [1, 2]) }.to raise_error(ArgumentError)
    expect { described_class.new("FLOAT32", "not-an-array") }.to raise_error(ArgumentError)
    expect { described_class.new("INTEGER8", [999]) }.to raise_error(Relate::DataError)
    expect { described_class.new("FLOAT32", [0.1]) }.to raise_error(Relate::DataError, /not exactly representable/)
  end
end
