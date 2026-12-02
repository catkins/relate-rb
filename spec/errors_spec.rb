# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Error hierarchy and metadata" do
  it "raises SyntaxError with compile stage and Neo4j/GQL codes" do
    Relate.connect do |conn|
      expect { conn.query("MATCH (n RETURN n") }.to raise_error(Relate::SyntaxError) do |err|
        expect(err).to be_a(Relate::DatabaseError)
        expect(err).to be_a(Relate::Error)
        expect(err.stage).to eq("compile")
        expect(err.code).to include("SyntaxError")
        expect(err.neo4j_code).to eq(err.code)
        expect(err.gql_status).to be_a(String)
        expect(err.retryable?).to be(false)
      end

      # Connection remains usable after error
      expect(conn.query("RETURN 1 AS ok").single[:ok]).to eq(1)
    end
  end

  it "raises ParameterError when a referenced Cypher parameter is missing" do
    Relate.connect do |conn|
      expect { conn.query("RETURN $missing AS x") }.to raise_error(Relate::ParameterError) do |err|
        expect(err.code).to be_a(String)
        expect(err.retryable?).to be(false)
      end
    end
  end

  it "raises DataError on runtime arithmetic error (division by zero)" do
    Relate.connect do |conn|
      expect { conn.query("RETURN 1 / 0 AS boom") }.to raise_error(Relate::DataError) do |err|
        expect(err.stage).to eq("runtime")
        expect(err.code).to eq("Neo.ClientError.Statement.ArithmeticError")
        expect(err.gql_status).to be_a(String)
      end
    end
  end

  it "raises ConstraintError on uniqueness violation and deleting a connected node" do
    Relate.connect do |conn|
      conn.query("CREATE CONSTRAINT person_email IF NOT EXISTS FOR (p:Person) REQUIRE p.email IS UNIQUE")
      conn.query("CREATE (:Person {email: 'alice@example.com'})")

      expect { conn.query("CREATE (:Person {email: 'alice@example.com'})") }
        .to raise_error(Relate::ConstraintError) do |err|
          expect(err.code).to include("Constraint")
          expect(err.retryable?).to be(false)
        end

      conn.query("CREATE (a:Node {k: 1})-[:LINK]->(b:Node {k: 2})")
      expect { conn.query("MATCH (a:Node {k: 1}) DELETE a") }
        .to raise_error(Relate::ConstraintError) do |err|
          expect(err.tck_class).to eq("ConstraintVerificationFailed")
        end
    end
  end

  it "raises ProcedureError for unknown procedures" do
    Relate.connect do |conn|
      expect { conn.query("CALL db.nonexistentProcedure()") }.to raise_error(Relate::ProcedureError) do |err|
        expect(err.code).to be_a(String)
      end
    end
  end
end
