# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Statement timeouts" do
  it "gets, sets, and clears statement_timeout and rejects invalid values" do
    Relate.connect do |conn|
      expect(conn.statement_timeout).to be_nil

      conn.statement_timeout = 2.5
      expect(conn.statement_timeout).to be_within(0.001).of(2.5)

      conn.statement_timeout = 0
      expect(conn.statement_timeout).to be_nil

      conn.set_statement_timeout(1)
      expect(conn.statement_timeout).to eq(1.0)

      conn.statement_timeout = nil
      expect(conn.statement_timeout).to be_nil

      expect { conn.statement_timeout = -1 }.to raise_error(ArgumentError)
      expect { conn.statement_timeout = Float::NAN }.to raise_error(ArgumentError)
      expect { conn.statement_timeout = Float::INFINITY }.to raise_error(ArgumentError)
      expect { conn.statement_timeout = "1" }.to raise_error(ArgumentError)
    end
  end

  it "cancels a long-running query with TimeoutError and leaves the connection usable" do
    Relate.connect do |conn|
      conn.statement_timeout = 0.05

      heavy_query = <<~CYPHER
        UNWIND range(1, 5000) AS a
        UNWIND range(1, 5000) AS b
        RETURN count(a + b) AS total
      CYPHER

      expect { conn.query(heavy_query) }.to raise_error(Relate::TimeoutError) do |err|
        expect(err.kind).to eq("StatementTimeout")
        expect(err.code).to eq("Neo.ClientError.Transaction.TransactionTimedOutClientConfiguration")
      end

      conn.statement_timeout = nil
      expect(conn.query("RETURN 42 AS ok").single[:ok]).to eq(42)
    end
  end
end
