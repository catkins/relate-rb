# frozen_string_literal: true

require "spec_helper"

RSpec.describe Relate::Database do
  describe ".open" do
    it "opens an in-memory database by default" do
      db = described_class.open
      expect(db.closed?).to be(false)
      expect(db.read_only?).to be(false)
      expect(db.safe_mode?).to be(false)

      conn = db.connect
      conn.query("CREATE (:Person {name: 'Alice'})")
      expect(conn.query("MATCH (p:Person) RETURN p.name AS name").single[:name]).to eq("Alice")

      conn.close
      db.close
      expect(db.closed?).to be(true)
    end

    it "supports block form with automatic close" do
      captured = nil
      result = described_class.open do |db|
        captured = db
        db.connect do |conn|
          conn.query("RETURN 1 + 2 AS sum").single[:sum]
        end
      end

      expect(result).to eq(3)
      expect(captured.closed?).to be(true)
    end

    it "supports Relate.open convenience alias" do
      val = Relate.open do |db|
        db.connect { |c| c.query("RETURN 'ok' AS status").single[:status] }
      end
      expect(val).to eq("ok")
    end

    it "persists data across close and reopen on a directory store" do
      Dir.mktmpdir do |dir|
        store = File.join(dir, "graph")

        described_class.open(store) do |db|
          db.connect do |conn|
            conn.query("CREATE (:Person {name: 'Alice', age: 30})")
            conn.query("CREATE (:Person {name: 'Bob', age: 28})")
            conn.query("MATCH (a:Person {name: 'Alice'}), (b:Person {name: 'Bob'}) CREATE (a)-[:KNOWS]->(b)")
          end
          db.checkpoint
          expect(db.snapshot_data_bytes).to be > 0
        end

        described_class.open(store) do |db|
          db.connect do |conn|
            names = conn.query("MATCH (a:Person)-[:KNOWS]->(b:Person) RETURN a.name AS a, b.name AS b").single
            expect(names[:a]).to eq("Alice")
            expect(names[:b]).to eq("Bob")
          end
        end
      end
    end

    it "supports read_only mode and refuses writes and explicit checkpoints" do
      Dir.mktmpdir do |dir|
        store = File.join(dir, "ro_graph")

        described_class.open(store) do |db|
          db.connect { |c| c.query("CREATE (:Item {id: 1})") }
        end

        described_class.open(store, read_only: true) do |db|
          expect(db.read_only?).to be(true)
          expect { db.checkpoint }.to raise_error(Relate::OperationalError)
          expect { db.flush }.not_to raise_error

          db.connect do |conn|
            expect(conn.query("MATCH (i:Item) RETURN i.id AS id").single[:id]).to eq(1)
            expect { conn.query("CREATE (:Item {id: 2})") }.to raise_error(Relate::OperationalError)
          end
        end
      end
    end

    it "refuses opening a missing store in read_only mode" do
      Dir.mktmpdir do |dir|
        missing = File.join(dir, "does_not_exist")
        expect { described_class.open(missing, read_only: true) }.to raise_error(Relate::OperationalError)
      end
    end

    it "supports ephemeral mode which detaches from the source directory" do
      Dir.mktmpdir do |dir|
        store = File.join(dir, "ephemeral_src")
        described_class.open(store) do |db|
          db.connect { |c| c.query("CREATE (:Seed {v: 42})") }
        end

        described_class.open(store, mode: :ephemeral) do |db|
          FileUtils.rm_rf(store)
          expect(db.read_only?).to be(true)
          val = db.connect { |c| c.query("MATCH (s:Seed) RETURN s.v AS v").single[:v] }
          expect(val).to eq(42)
        end
      end
    end

    it "enforces safe_mode restrictions" do
      described_class.open(":memory:", safe_mode: true) do |db|
        expect(db.safe_mode?).to be(true)
        db.connect do |conn|
          expect { conn.query("CREATE (n {x: 1})") }.to raise_error(Relate::DatabaseError)
          conn.query("CREATE (:Labeled {x: 1})")
          expect { conn.query("MATCH (n:Labeled) RETURN n") }.to raise_error(Relate::DatabaseError)
          row = conn.query("MATCH (n:Labeled) RETURN n.x AS x LIMIT 1").single
          expect(row[:x]).to eq(1)
        end
      end
    end

    it "reports memory usage and respects logical_graph_size_limit" do
      described_class.open(":memory:", logical_graph_size_limit: 10_000_000) do |db|
        usage = db.memory_usage
        expect(usage[:used_bytes]).to be_a(Integer)
        expect(usage[:limit_bytes]).to eq(10_000_000)
      end
    end

    it "validates invalid open options" do
      expect { described_class.open(":memory:", mode: :invalid) }.to raise_error(ArgumentError)
      expect { described_class.open(":memory:", read_only: true, mode: :writable) }.to raise_error(ArgumentError)
      expect { described_class.open(":memory:", checkpoint_interval: -1) }.to raise_error(ArgumentError)
      expect { described_class.open(":memory:", durability_mode: :invalid) }.to raise_error(Relate::DatabaseError)
    end
  end

  describe "#close" do
    it "is idempotent and raises ClosedError on subsequent operations" do
      db = described_class.open
      db.close
      expect { db.close }.not_to raise_error
      expect(db.closed?).to be(true)
      expect(db.inspect).to eq("#<Relate::Database closed>")

      expect { db.connect }.to raise_error(Relate::ClosedError)
      expect { db.checkpoint }.to raise_error(Relate::ClosedError)
      expect { db.flush }.to raise_error(Relate::ClosedError)
      expect { db.read_only? }.to raise_error(Relate::ClosedError)
      expect { db.safe_mode? }.to raise_error(Relate::ClosedError)
      expect { db.memory_usage }.to raise_error(Relate::ClosedError)
      expect { db.snapshot_data_bytes }.to raise_error(Relate::ClosedError)
    end
  end
end
