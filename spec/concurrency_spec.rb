# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Thread safety and GVL release" do
  it "supports concurrent connections across multiple Ruby threads on one Database" do
    Relate::Database.open do |db|
      db.connect do |conn|
        conn.query("UNWIND range(1, 50) AS i CREATE (:Item {id: i})")
      end

      threads = 8.times.map do |t|
        Thread.new do
          db.connect do |conn|
            20.times do |i|
              res = conn.query("MATCH (n:Item) WHERE n.id <= $limit RETURN count(n) AS c", limit: (i % 50) + 1)
              expect(res.single[:c]).to eq((i % 50) + 1)
            end
            conn.query("CREATE (:Worker {thread_id: $tid})", tid: t)
          end
        end
      end

      threads.each(&:join)

      db.connect do |conn|
        expect(conn.query("MATCH (w:Worker) RETURN count(w) AS c").single[:c]).to eq(8)
      end
    end
  end

  it "releases the GVL during query execution so other Ruby threads make progress" do
    Relate::Database.open do |db|
      ticks = 0
      running = true

      ticker = Thread.new do
        while running
          ticks += 1
          sleep(0.005)
        end
      end

      db.connect do |conn|
        conn.statement_timeout = 0.25
        begin
          conn.query(<<~CYPHER)
            UNWIND range(1, 3000) AS a
            UNWIND range(1, 3000) AS b
            RETURN count(a + b) AS total
          CYPHER
        rescue Relate::TimeoutError
          # expected if query exceeds 250ms
        end
      end

      running = false
      ticker.join

      expect(ticks).to be >= 3
    end
  end
end
