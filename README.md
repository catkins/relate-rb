# relate-rb

Idiomatic Ruby 4+ bindings for [Relate](https://github.com/relatedb/relate), an embedded local OpenCypher graph database written in Rust.

Queries run in-process with zero network round-trips, supporting both in-memory (`":memory:"`) and persistent transactional filesystem stores (WAL + Parquet snapshots).

## Requirements

- Ruby 4.0 or later
- When compiling from source: Rust 1.99+ and `libclang-dev` (pre-built native gems require no Rust toolchain)

## Installation

Add to your `Gemfile`:

```ruby
gem "relate"
```

Or install directly:

```bash
gem install relate
```

## Quick Start

### Single-handle convenience (`Relate.connect`)

```ruby
require "relate"

Relate.connect(":memory:") do |conn|
  conn.query("CREATE (:Person {name: $name, age: $age})", name: "Alice", age: 30)
  conn.query("CREATE (:Person {name: $name, age: $age})", name: "Bob", age: 28)
  conn.query(<<~CYPHER)
    MATCH (a:Person {name: 'Alice'}), (b:Person {name: 'Bob'})
    CREATE (a)-[:KNOWS {since: 2020}]->(b)
  CYPHER

  result = conn.query(<<~CYPHER)
    MATCH (a:Person)-[r:KNOWS]->(b:Person)
    RETURN a.name AS from, b.name AS to, r.since AS since
  CYPHER

  result.each do |row|
    puts "#{row[:from]} -> #{row[:to]} (since #{row[:since]})"
  end
end
```

### Multi-connection `Database` handle (`Relate::Database.open`)

```ruby
Relate::Database.open("/tmp/my-graph") do |db|
  db.connect do |conn|
    conn.transaction do |tx|
      tx.query("CREATE (:Note {title: $title})", title: "Graph notes")
    end
  end

  db.checkpoint
end
```

## Features

- **In-process OpenCypher 25 engine** with GVL release during database open, queries, commits, rollbacks, and checkpoints so multi-threaded Ruby apps (Puma, Sidekiq) run concurrently.
- **Explicit and block-scoped transactions** (`conn.transaction { |tx| ... }` with automatic commit/rollback, plus `begin`/`commit`/`rollback` returning commit bookmarks like `"relate:1"`).
- **Rich Cypher value types**: `Relate::Node`, `Relate::Relationship`, `Relate::Path`, `Relate::Point` (2D/3D), `Relate::Duration`, `Relate::Temporal` (IANA-zoned datetimes, local datetimes, times), `Relate::Vector` (CIP-200 embeddings), plus stdlib `Date` and nanosecond-precision `Time`.
- **Result ergonomics**: `Result` includes `Enumerable`, provides `single`, `rows`, `columns`/`keys`, `column_types`, `stats`, `consume`/`summary` (`ResultSummary`), `graph` (`ResultGraph`), `notifications`, and `plan` (`EXPLAIN`/`PROFILE`).
- **Structured error hierarchy**: `Relate::Error` with typed subclasses (`SyntaxError`, `ParameterError`, `DataError`, `ConstraintError`, `TimeoutError`, `TransactionError`, `ClosedError`, `OperationalError`, `ProcedureError`, `NotSupportedError`, `InternalError`, `ResultNotSingleError`) carrying engine metadata (`kind`, `tck_class`, `code`, `gql_status`, `stage`, `retryable?`).
- **Safety controls**: `read_only: true`, `mode: :ephemeral` / `:follow`, `safe_mode: true`, `conn.access_mode = :read`, and `conn.statement_timeout = 1.5`.

## Development

```bash
mise install
mise run test
mise run lint
```

## License

Apache-2.0
