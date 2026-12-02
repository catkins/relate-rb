# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Graph values (Node, Relationship, Path, Point, ResultGraph)" do
  it "returns rich Node, Relationship, and Path objects with element IDs" do
    Relate.connect do |conn|
      conn.query(<<~CYPHER)
        CREATE (a:Person:Admin {name: 'Alice', tags: ['ruby', 'rust']}),
               (b:Person {name: 'Bob'}),
               (c:Person {name: 'Carol'}),
               (a)-[:KNOWS {since: 2020}]->(b),
               (b)-[:KNOWS {since: 2022}]->(c)
      CYPHER

      row = conn.query(<<~CYPHER).single
        MATCH p = (a:Person {name: 'Alice'})-[r:KNOWS]->(b:Person)-[:KNOWS]->(c:Person)
        RETURN a, r, b, p, elementId(a) AS a_eid, elementId(r) AS r_eid
      CYPHER

      node = row[:a]
      rel = row[:r]
      path = row[:p]

      expect(node).to be_a(Relate::Node)
      expect(node.element_id).to eq(row[:a_eid])
      expect(node.labels).to contain_exactly("Person", "Admin")
      expect(node[:name]).to eq("Alice")
      expect(node["name"]).to eq("Alice")
      expect(node.fetch(:name)).to eq("Alice")
      expect(node.key?(:name)).to be(true)
      expect(node.key?(:missing)).to be(false)

      # Round-trip elementId back into Cypher
      found = conn.query("MATCH (n) WHERE elementId(n) = $eid RETURN n.name AS name", eid: node.element_id).single
      expect(found[:name]).to eq("Alice")

      # data() deep-copies nested structures
      node_data = node.data
      node_data["tags"] << "mutated"
      expect(node[:tags]).to eq(%w[ruby rust])

      expect(node.to_h).to include(id: node.id, element_id: node.element_id, labels: node.labels)

      expect(rel).to be_a(Relate::Relationship)
      expect(rel.element_id).to eq(row[:r_eid])
      expect(rel.type).to eq("KNOWS")
      expect(rel.start_node).to eq(node.id)
      expect(rel.end_node).to eq(row[:b].id)
      expect(rel.start).to eq(node.id)
      expect(rel.end).to eq(row[:b].id)
      expect(rel.start_node_element_id).to eq(node.element_id)
      expect(rel.end_node_element_id).to eq(row[:b].element_id)
      expect(rel[:since]).to eq(2020)
      expect(rel.to_h).to include(id: rel.id, type: "KNOWS", start_node: node.id, end_node: row[:b].id)

      expect(path).to be_a(Relate::Path)
      expect(path.length).to eq(2)
      expect(path.nodes.map { |n| n[:name] }).to eq(%w[Alice Bob Carol])
      expect(path.relationships.map(&:type)).to eq(%w[KNOWS KNOWS])
      expect(path.data).to eq(
        [
          { "name" => "Alice", "tags" => %w[ruby rust] },
          "KNOWS",
          { "name" => "Bob" },
          "KNOWS",
          { "name" => "Carol" }
        ]
      )
    end
  end

  it "extracts deduplicated ResultGraph from direct, path, and nested entities" do
    Relate.connect do |conn|
      conn.query(<<~CYPHER)
        CREATE (a:Person {name: 'Alice'}),
               (b:Person {name: 'Bob'}),
               (a)-[:KNOWS]->(b),
               (b)-[:KNOWS]->(a)
      CYPHER

      result = conn.query(<<~CYPHER)
        MATCH p = (a:Person)-[r:KNOWS]->(b:Person)
        RETURN a, { rel: r, nodes: [a, b] } AS bag, p
      CYPHER

      graph = result.graph
      expect(graph).to be_a(Relate::ResultGraph)
      expect(graph.nodes.length).to eq(2)
      expect(graph.relationships.length).to eq(2)
      expect(graph.size).to eq(4)
      expect(graph.empty?).to be(false)
      expect(graph.nodes.map(&:id)).to eq(graph.nodes.map(&:id).sort)
      expect(graph.relationships.map(&:id)).to eq(graph.relationships.map(&:id).sort)

      empty_graph = conn.query("RETURN 1 AS x").graph
      expect(empty_graph.empty?).to be(true)
      expect(empty_graph.size).to eq(0)
    end
  end

  it "round-trips 2D and 3D Point values with CRS names" do
    Relate.connect do |conn|
      p2d = Relate::Point.new(srid: 4326, x: 144.9631, y: -37.8136)
      expect(p2d.crs).to eq("wgs-84")
      expect(p2d.longitude).to eq(144.9631)
      expect(p2d.latitude).to eq(-37.8136)
      expect(p2d.height).to be_nil

      p3d = Relate::Point.new(srid: 9157, x: 1.0, y: 2.0, z: 3.5)
      expect(p3d.crs).to eq("cartesian-3d")
      expect(p3d.height).to eq(3.5)

      row = conn.query("RETURN $p2d AS p2d, $p3d AS p3d", p2d: p2d, p3d: p3d).single
      expect(row[:p2d]).to eq(p2d)
      expect(row[:p3d]).to eq(p3d)
      expect(row[:p2d].hash).to eq(p2d.hash)
    end
  end
end
