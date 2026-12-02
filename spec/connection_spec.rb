# frozen_string_literal: true

require "spec_helper"

RSpec.describe Relate::Connection do
  describe "Relate.connect" do
    it "opens a database and yields a connection that closes cleanly" do
      captured = nil
      out = Relate.connect do |conn|
        captured = conn
        conn.execute("CREATE (:Person {name: $name})", name: "Alice")
        conn.query("MATCH (p:Person) RETURN p.name AS name").single[:name]
      end

      expect(out).to eq("Alice")
      expect(captured.closed?).to be(true)
    end

    it "persists changes to a directory when closed" do
      Dir.mktmpdir do |dir|
        store = File.join(dir, "connect_store")

        Relate.connect(store) do |conn|
          conn.query("CREATE (:City {name: 'Melbourne'})")
        end

        Relate.connect(store) do |conn|
          expect(conn.query("MATCH (c:City) RETURN c.name AS name").single[:name]).to eq("Melbourne")
        end
      end
    end
  end

  describe "#query and #query_many" do
    it "accepts positional Hash params or keyword params, and rejects both together" do
      Relate.connect do |conn|
        r1 = conn.query("RETURN $x + $y AS total", { x: 2, "y" => 3 })
        expect(r1.single[:total]).to eq(5)

        r2 = conn.query("RETURN $x * $y AS prod", x: 4, y: 5)
        expect(r2.single[:prod]).to eq(20)

        expect do
          conn.query("RETURN $x", { x: 1 }, y: 2)
        end.to raise_error(ArgumentError, /not both/)
      end
    end

    it "executes query_many / executemany for each param set and handles empty list" do
      Relate.connect do |conn|
        empty = conn.query_many("CREATE (:Tag {name: $name})", [])
        expect(empty.empty?).to be(true)
        expect(empty.columns).to eq([])

        last = conn.executemany(
          "CREATE (t:Tag {name: $name}) RETURN t.name AS name",
          [{ name: "ruby" }, { name: "rust" }, { name: "graph" }]
        )
        expect(last.single[:name]).to eq("graph")
        expect(conn.node_count).to eq(3)
      end
    end
  end

  describe "introspection helpers" do
    it "reports node_count, relationship_count, labels, and relationship_types" do
      Relate.connect do |conn|
        expect(conn.node_count).to eq(0)
        expect(conn.relationship_count).to eq(0)
        expect(conn.labels).to eq([])
        expect(conn.relationship_types).to eq([])

        conn.query(<<~CYPHER)
          CREATE (a:Person {name: 'Alice'}),
                 (b:Company {name: 'Buildkite'}),
                 (a)-[:WORKS_AT]->(b),
                 (a)-[:FOLLOWS]->(b)
        CYPHER

        expect(conn.node_count).to eq(2)
        expect(conn.relationship_count).to eq(2)
        expect(conn.labels).to eq(%w[Company Person])
        expect(conn.relationship_types).to eq(%w[FOLLOWS WORKS_AT])
      end
    end
  end

  describe "#access_mode" do
    it "defaults to :write and refuses writes/DDL when set to :read" do
      Relate.connect do |conn|
        expect(conn.access_mode).to eq(:write)
        conn.query("CREATE (:Item {name: 'a'})")

        conn.access_mode = :read
        expect(conn.access_mode).to eq(:read)
        expect(conn.query("MATCH (i:Item) RETURN i.name AS name").single[:name]).to eq("a")

        expect { conn.query("CREATE (:Item {name: 'b'})") }.to raise_error(Relate::OperationalError) do |err|
          expect(err.kind).to eq("AccessMode")
          expect(err.code).to eq("Neo.ClientError.Statement.AccessMode")
        end

        conn.set_access_mode(:write)
        conn.query("CREATE (:Item {name: 'b'})")
        expect(conn.node_count).to eq(2)

        expect { conn.access_mode = :unknown }.to raise_error(ArgumentError)
      end
    end
  end

  describe "#close" do
    it "rolls back open transactions and leaves parent Database open for db.connect" do
      Relate::Database.open do |db|
        c1 = db.connect
        c1.begin
        c1.query("CREATE (:Temp {v: 1})")
        c1.close
        expect(c1.closed?).to be(true)
        expect { c1.close }.not_to raise_error
        expect(c1.inspect).to eq("#<Relate::Connection closed>")

        expect { c1.query("RETURN 1") }.to raise_error(Relate::ClosedError)

        c2 = db.connect
        expect(c2.node_count).to eq(0)
        c2.close
      end
    end
  end
end
