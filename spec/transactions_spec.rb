# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Transactions and bookmarks" do
  it "commits on normal completion of #transaction and rolls back on exception" do
    Relate.connect do |conn|
      returned = conn.transaction do |tx|
        expect(tx.in_transaction?).to be(true)
        tx.query("CREATE (:Person {name: 'Alice'})")
        tx.query("CREATE (:Person {name: 'Bob'})")
        :done
      end

      expect(returned).to eq(:done)
      expect(conn.in_transaction?).to be(false)
      expect(conn.node_count).to eq(2)

      expect do
        conn.transaction do |tx|
          tx.query("CREATE (:Person {name: 'Carol'})")
          raise "abort!"
        end
      end.to raise_error(RuntimeError, "abort!")

      expect(conn.in_transaction?).to be(false)
      expect(conn.node_count).to eq(2)
    end
  end

  it "returns monotonic bookmarks from explicit commits and nil for read-only transactions" do
    Relate.connect do |conn|
      conn.begin
      expect(conn.in_transaction?).to be(true)
      conn.query("RETURN 1 AS x")
      expect(conn.commit).to be_nil

      conn.begin
      res = conn.query("CREATE (:Item {n: 1})")
      expect(res.bookmark).to be_nil
      bm1 = conn.commit
      expect(bm1).to match(/\Arelate:\d+\z/)

      conn.begin
      conn.query("CREATE (:Item {n: 2})")
      bm2 = conn.commit
      expect(bm2).to match(/\Arelate:\d+\z/)
      expect(bm2.split(":").last.to_i).to be > bm1.split(":").last.to_i
    end
  end

  it "isolates concurrent transactions and surfaces retryable write-write conflicts" do
    Relate::Database.open do |db|
      c1 = db.connect
      c2 = db.connect

      c1.query("CREATE (:Counter {id: 1, val: 0})")

      c1.begin
      c2.begin

      # Snapshot isolation: c2 does not see c1's uncommitted write
      c1.query("MATCH (c:Counter {id: 1}) SET c.val = 10")
      expect(c2.query("MATCH (c:Counter {id: 1}) RETURN c.val AS val").single[:val]).to eq(0)

      # Both mutate the same node property -> write-write conflict on second commit
      c2.query("MATCH (c:Counter {id: 1}) SET c.val = 20")
      expect(c1.commit).to match(/\Arelate:\d+\z/)

      expect { c2.commit }.to raise_error(Relate::TransactionError) do |err|
        expect(err.retryable?).to be(true)
        expect(err.retriable?).to be(true)
      end

      c2.rollback if c2.in_transaction?
      expect(c2.query("MATCH (c:Counter {id: 1}) RETURN c.val AS val").single[:val]).to eq(10)

      c1.close
      c2.close
    end
  end

  it "raises TransactionError for invalid transaction lifecycle calls" do
    Relate.connect do |conn|
      expect { conn.commit }.to raise_error(Relate::TransactionError)
      expect { conn.rollback }.to raise_error(Relate::TransactionError)

      conn.begin
      expect { conn.begin }.to raise_error(Relate::TransactionError)
      conn.rollback
    end
  end
end
