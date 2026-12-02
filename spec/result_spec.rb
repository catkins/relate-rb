# frozen_string_literal: true

require "spec_helper"

RSpec.describe Relate::Result do
  it "provides Enumerable iteration, columns, column_types, single, stats, and summary" do
    Relate.connect do |conn|
      write_res = conn.query("CREATE (:Person {name: 'Alice', age: 30}), (:Person {name: 'Bob', age: 28})")
      expect(write_res.rowcount).to eq(-1)
      expect(write_res.query_type).to eq("w")
      expect(write_res.stats[:nodes_created]).to eq(2)
      expect(write_res.stats[:properties_set]).to eq(4)
      expect(write_res.stats[:labels_added]).to eq(2)
      expect(write_res.stats.keys).to contain_exactly(
        :nodes_created,
        :nodes_deleted,
        :relationships_created,
        :relationships_deleted,
        :properties_set,
        :labels_added,
        :labels_removed,
        :indexes_added,
        :indexes_removed,
        :constraints_added,
        :constraints_removed
      )
      expect(write_res.bookmark).to match(/\Arelate:\d+\z/)

      res = conn.query("MATCH (p:Person) RETURN p.name AS name, p.age AS age ORDER BY p.age ASC")
      expect(res.columns).to eq(%w[name age])
      expect(res.keys).to eq(%w[name age])
      expect(res.column_types).to eq(%w[STRING INTEGER])
      expect(res.rowcount).to eq(2)
      expect(res.size).to eq(2)
      expect(res.empty?).to be(false)
      expect(res.query_type).to eq("r")
      expect(res.namespace).to eq("neo4j")
      expect(res.bookmark).to be_nil
      expect(res.elapsed_ms).to be >= 0.0
      expect(res.parse_ms + res.plan_ms + res.execute_ms).to be <= res.elapsed_ms + 1.0

      names = res.map { |row| row[:name] }
      expect(names).to eq(%w[Bob Alice])

      first = res.first
      expect(first["name"]).to eq("Bob")
      expect(first[:age]).to eq(28)
      expect(first[0]).to eq("Bob")
      expect(first[1]).to eq(28)
      expect(first.name).to eq("Bob")
      expect(first.age).to eq(28)
      expect(first.respond_to?(:name)).to be(true)
      expect(first.respond_to?(:nonexistent)).to be(false)
      expect(first.keys).to eq(%w[name age])
      expect(first.values).to eq(["Bob", 28])
      expect(first.to_h).to eq({ "name" => "Bob", "age" => 28 })
      expect(first).to eq({ "name" => "Bob", "age" => 28 })
      expect(first.fetch(:name)).to eq("Bob")
      expect(first.fetch(1)).to eq(28)
      expect(first.fetch(:missing, :fallback)).to eq(:fallback)
      expect(first.fetch(99, "name")).to eq("name")
      expect(first.fetch(-1)).to eq(28)
      expect { first.fetch(99) }.to raise_error(IndexError)
      expect { first.fetch(:missing) }.to raise_error(KeyError)

      summary = res.consume
      expect(summary).to be_a(Relate::ResultSummary)
      expect(summary.query_type).to eq("r")
      expect(summary.namespace).to eq("neo4j")
      expect(summary.counters).to eq(res.stats)
      expect(res.summary).to equal(summary)
    end
  end

  it "raises ResultNotSingleError with row_count when single is called on 0 or >1 rows" do
    Relate.connect do |conn|
      empty = conn.query("UNWIND [] AS x RETURN x")
      expect { empty.single }.to raise_error(Relate::ResultNotSingleError) do |err|
        expect(err.row_count).to eq(0)
      end

      two = conn.query("UNWIND [1, 2] AS x RETURN x")
      expect { two.single }.to raise_error(Relate::ResultNotSingleError) do |err|
        expect(err.row_count).to eq(2)
      end
    end
  end
end
