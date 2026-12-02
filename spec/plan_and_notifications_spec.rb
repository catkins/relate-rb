# frozen_string_literal: true

require "spec_helper"

RSpec.describe "EXPLAIN, PROFILE, and query notifications" do
  it "returns a structured relate.plan/v1 document for EXPLAIN and PROFILE" do
    Relate.connect do |conn|
      conn.query("CREATE (:Person {name: 'Alice'}), (:Person {name: 'Bob'})")

      plain = conn.query("MATCH (p:Person) RETURN p.name AS name")
      expect(plain.plan).to be_nil
      expect(plain.notifications).to eq([])

      explained = conn.query("EXPLAIN MATCH (p:Person) RETURN p.name AS name")
      expect(explained.plan).to be_a(Hash)
      expect(explained.plan[:schema]).to eq("relate.plan/v1")
      expect(explained.plan[:profiled]).to be(false)
      expect(explained.plan[:root]).to be_a(Hash)
      expect(explained.plan[:root][:operator]).to be_a(String)
      expect(explained.query_type).to eq("r")

      profiled = conn.query("PROFILE MATCH (p:Person) RETURN p.name AS name")
      expect(profiled.plan[:schema]).to eq("relate.plan/v1")
      expect(profiled.plan[:profiled]).to be(true)
      expect(profiled.plan[:root][:actual]).to be_a(Hash)
      expect(profiled.plan[:root][:actual][:rows]).to eq(2)
    end
  end

  it "populates notifications on EXPLAIN for Cartesian products" do
    Relate.connect do |conn|
      conn.query("CREATE (:Person {name: 'Alice'}), (:Person {name: 'Bob'})")

      explained = conn.query("EXPLAIN MATCH (a:Person), (b:Person) RETURN a.name, b.name")
      expect(explained.notifications).not_to be_empty
      notif = explained.notifications.first
      expect(notif[:code]).to include("CartesianProduct")
      expect(%w[INFORMATION WARNING]).to include(notif[:severity])
      expect(notif[:category]).to eq("PERFORMANCE")
      expect(notif[:title]).to be_a(String)
      expect(notif[:description]).to be_a(String)
      expect(notif[:remedy]).to be_a(String)
    end
  end
end
