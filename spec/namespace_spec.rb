# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Namespaces and preview features" do
  it "defaults to neo4j and allows switching to system between transactions" do
    Relate.connect do |conn|
      expect(conn.namespace).to eq("neo4j")

      conn.namespace = "SYSTEM"
      expect(conn.namespace).to eq("system")
      res = conn.query("SHOW DATABASES")
      expect(res.namespace).to eq("system")
      expect(res.map { |r| r[:name] }).to include("neo4j")

      conn.set_namespace("neo4j")
      expect(conn.namespace).to eq("neo4j")

      # Cannot switch namespace inside a transaction
      conn.begin
      expect { conn.namespace = "system" }.to raise_error(Relate::OperationalError)
      conn.rollback
    end
  end

  it "rejects unknown namespaces with OperationalError" do
    expect { Relate.connect(":memory:", namespace: "nonexistent") }.to raise_error(Relate::OperationalError) do |err|
      expect(err.kind).to eq("DatabaseNotFound")
    end
  end

  it "gates system_ontologies behind the ontology preview feature" do
    expect { Relate.connect(":memory:", namespace: "system_ontologies") }.to raise_error(Relate::OperationalError)

    Relate.connect(":memory:", namespace: "system_ontologies", preview: "ontology") do |conn|
      expect(conn.namespace).to eq("system_ontologies")
    end
  end
end
