# relatedb

Ruby 4+ bindings for [Relate](https://github.com/relatedb/relate), an embedded OpenCypher graph database written in Rust.

Queries run in-process with no network server. Databases can live in memory (`":memory:"`) or on disk as a transactional directory or `.rl` bundle (WAL + Parquet snapshots).

## Requirements

- Ruby 4.0 or later
- When compiling from source: Rust 1.99+ and `libclang-dev` (pre-built native gems do not require Rust)

## Installation

Add the gem to your `Gemfile`:

```ruby
gem "relatedb"
```

Or install it directly:

```bash
gem install relatedb
```

You can load the gem with either `require "relatedb"` or `require "relate"`. All classes live under the `Relate` module.

## Opening a Database

There are two ways to open a database, matching Relate's Python and Node.js bindings:

- **`Relate.connect`** opens a database and a connection together. Closing the connection also closes the underlying database. Use this for single-connection scripts and tests.
- **`Relate::Database.open`** (or `Relate.open`) opens a shared database handle from which you can open multiple independent `Relate::Connection` instances.

Both methods accept a block and close the resource automatically when the block exits.

### Single connection (`Relate.connect`)

```ruby
require "relatedb"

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

### Shared database handle (`Relate::Database.open`)

```ruby
require "relatedb"

Relate::Database.open("/path/to/my-graph") do |db|
  db.connect do |conn|
    conn.transaction do |tx|
      tx.query("CREATE (:Note {title: $title})", title: "Graph notes")
    end
  end

  # Compact WAL entries into a Parquet snapshot.
  db.checkpoint
end
```

### Open options

Both `Relate::Database.open` and `Relate.connect` accept these keyword options:

| Option | Type | Description |
| --- | --- | --- |
| `read_only` | `Boolean` | Load once and refuse writes and checkpoints (default `false`). |
| `mode` | `Symbol`, `String` | Explicit open mode: `:writable`, `:read_only`, `:follow`, or `:ephemeral`. Overrides `read_only`. |
| `preview` | `String`, `Array` | Preview features to enable, e.g. `"ontology"` or `[:ontology]`. |
| `safe_mode` | `Boolean` | Refuse dangerous statements such as unlabeled node creation or unbounded `MATCH` reads (default `false`). |
| `durability_mode` | `Symbol`, `String` | Commit durability policy: `:full`, `:everysecond`, or `:snapshot`. |
| `checkpoint_interval` | `Numeric` | Background checkpoint interval in seconds (`0` disables the timer). |
| `logical_graph_size_limit` | `Integer` | Live graph and index cap in bytes (`0` for unlimited). |
| `wal_payload_limit` | `Integer` | Per-commit WAL payload cap in bytes. |
| `max_traversal_depth` | `Integer` | Maximum explicit variable-length traversal hop bound. |
| `expression_memory_limit` | `Integer` | Per-allocation expression cap in bytes (`0` disables). |
| `load_csv_dir` | `String` | Existing directory allowed for local `LOAD CSV`. |
| `load_csv_max_bytes` | `Integer` | Maximum bytes read per CSV source. |
| `wal_dir` | `String` | Custom WAL directory path (ignored for `":memory:"`). |

`Relate.connect` and `db.connect` also accept `namespace:` (`"neo4j"` by default, `"system"`, or `"system_ontologies"` when the `ontology` preview feature is enabled).

#### Open modes for concurrent access

A persistent directory allows only one `:writable` process at a time (enforced by a writer lock). Other processes can open the same directory with:

- `read_only: true` or `mode: :read_only` — reads a fixed snapshot at open time.
- `mode: :follow` — read-only handle that refreshes automatically when the writer commits or checkpoints.
- `mode: :ephemeral` — loads the persisted graph into memory; writes stay in memory and are discarded on close.

## Running Queries

### Parameters

Pass query parameters as keyword arguments or a `Hash` (not both in the same call):

```ruby
conn.query("CREATE (:Person {name: $name, tags: $tags})", name: "Alice", tags: %w[admin dev])

# Hash form (useful when parameter names collide with Ruby syntax or are dynamic)
conn.query("MATCH (p:Person {name: $name}) RETURN p", { "name" => "Alice" })
```

Use `query_many` (alias `executemany`) to run the same statement for an array of parameter hashes. Each entry executes in order, and `query_many` returns the final `Relate::Result` (or an empty result if the array is empty):

```ruby
people = [
  { name: "Alice", age: 30 },
  { name: "Bob", age: 28 }
]
conn.query_many("CREATE (:Person {name: $name, age: $age})", people)
```

`execute` is an alias for `query`.

### Working with Results and Records

`conn.query` returns a `Relate::Result` (which includes `Enumerable`) yielding `Relate::Record` rows:

```ruby
result = conn.query("MATCH (p:Person) RETURN p.name AS name, p.age AS age ORDER BY p.age")

result.columns      # => ["name", "age"]  (alias: keys)
result.column_types # => {"name" => "STRING", "age" => "INTEGER"}
result.size         # => 2                (aliases: length, rowcount)
result.empty?       # => false
result.first        # => #<Relate::Record name="Bob" age=28>
result.data         # => [{"name" => "Bob", "age" => 28}, {"name" => "Alice", "age" => 30}]
```

Use `single` when a query must return exactly one row. It raises `Relate::ResultNotSingleError` (with `#row_count`) if zero or more than one row is returned:

```ruby
row = conn.query("MATCH (p:Person {name: $name}) RETURN p.age AS age", name: "Alice").single
row[:age]   # => 30
row["age"]  # => 30
row[0]      # => 30
row.age     # => 30  (attribute access when column name is a valid Ruby identifier)
row.fetch(:age)
row.to_h    # => {"age" => 30}
```

### Summary, counters, plans, and notifications

Call `result.summary` (alias `consume`) for a `Relate::ResultSummary`, or read the fields directly on `Result`:

```ruby
result = conn.query("CREATE (:Person {name: 'Carol'})")

result.query_type    # => "w" ("r", "w", "rw", or "s")
result.stats         # => {nodes_created: 1, labels_added: 1, properties_set: 1, ...}
result.bookmark      # => "relate:3" (commit bookmark for write queries, nil for reads)
result.elapsed_ms    # => 0.42 (also parse_ms, plan_ms, execute_ms)
result.notifications # => [...] (engine warnings/notices)

# EXPLAIN and PROFILE attach the query plan tree
profile = conn.query("PROFILE MATCH (p:Person) RETURN count(p) AS n")
profile.plan         # => {schema: "relate.plan/v1", profiled: true, root: {operator: ..., ...}}
```

### Extracting graph entities (`ResultGraph`)

`result.graph` walks all rows (including nested lists, maps, and paths) and collects unique nodes and relationships into a `Relate::ResultGraph`:

```ruby
result = conn.query("MATCH p = (a:Person)-[r:KNOWS]->(b:Person) RETURN p")
graph = result.graph

graph.nodes         # => [Relate::Node, ...]
graph.relationships # => [Relate::Relationship, ...]
```

### Inspection helpers

Connections expose convenience methods for inspecting the active namespace:

```ruby
conn.node_count          # => Integer
conn.relationship_count  # => Integer
conn.labels              # => ["Person", ...]
conn.relationship_types  # => ["KNOWS", ...]
```

Databases expose storage metrics:

```ruby
db.memory_usage          # => Integer (bytes)
db.snapshot_data_bytes   # => Integer (bytes)
db.read_only?            # => true/false
db.safe_mode?            # => true/false
```

## Value Types

### Type mapping

| Cypher type | Ruby type (returned) | Ruby types accepted as parameters |
| --- | --- | --- |
| `NULL` | `nil` | `nil` |
| `BOOLEAN` | `true` / `false` | `true` / `false` |
| `INTEGER` | `Integer` (signed 64-bit) | `Integer` |
| `FLOAT` | `Float` | `Float` |
| `STRING` | `String` (UTF-8) | `String`, `Symbol` |
| `LIST` | `Array` | `Array` |
| `MAP` | `Hash` (String keys) | `Hash` (String or Symbol keys) |
| `NODE` | `Relate::Node` | — |
| `RELATIONSHIP` | `Relate::Relationship` | — |
| `PATH` | `Relate::Path` | — |
| `DATE` | `Date` | `Date` |
| `ZONED DATETIME` (fixed offset) | `Time` (nanosecond precision) | `Time`, `Relate::Temporal` |
| `ZONED DATETIME` (IANA zone) | `Relate::Temporal` (`kind: :datetime`) | `Relate::Temporal` |
| `LOCAL DATETIME` | `Relate::Temporal` (`kind: :local_datetime`) | `Relate::Temporal` |
| `ZONED TIME` | `Relate::Temporal` (`kind: :time`) | `Relate::Temporal` |
| `LOCAL TIME` | `Relate::Temporal` (`kind: :local_time`) | `Relate::Temporal` |
| `DURATION` | `Relate::Duration` | `Relate::Duration` |
| `POINT` | `Relate::Point` | `Relate::Point` |
| `VECTOR` | `Relate::Vector` | `Relate::Vector` |

### Graph values (`Node`, `Relationship`, `Path`)

```ruby
row = conn.query("MATCH (a:Person)-[r:KNOWS]->(b:Person) RETURN a, r, b").single

node = row[:a]
node.id          # => Integer
node.element_id  # => String
node.labels      # => ["Person"]
node.properties  # => {"name" => "Alice", "age" => 30}
node[:name]      # => "Alice"

rel = row[:r]
rel.id                    # => Integer
rel.type                  # => "KNOWS"
rel.start_node            # => Integer (alias: start)
rel.end_node              # => Integer (alias: end)
rel.start_node_element_id # => String
rel.end_node_element_id   # => String
rel[:since]               # => 2020
```

`Relate::Path` exposes `path.nodes`, `path.relationships`, and `path.length` (alias `size`).

### Temporal, Duration, Point, and Vector values

```ruby
require "date"

# Date and Time
conn.query(
  "RETURN $d AS d, $t AS t",
  d: Date.new(2025, 6, 15),
  t: Time.utc(2025, 6, 15, 12, 30, 45, Rational(123_456_789, 1000))
)

# IANA-zoned datetime, local datetime, and time types
zoned = Relate::Temporal.datetime(
  year: 2025,
  month: 6,
  day: 15,
  hour: 10,
  minute: 0,
  offset_seconds: 36_000,
  zone_name: "Australia/Sydney"
)
local_dt = Relate::Temporal.local_datetime(year: 2025, month: 6, day: 15, hour: 10)
local_t = Relate::Temporal.local_time(hour: 10, minute: 30)
zoned.to_time # => Ruby Time (preserves offset and nanoseconds)

# Duration
dur = Relate::Duration.new(months: 1, days: 2, seconds: 30, nanoseconds: 500_000_000)

# Point (WGS-84 2D: 4326, WGS-84 3D: 4979, Cartesian 2D: 7203, Cartesian 3D: 9157)
sydney = Relate::Point.new(srid: 4326, x: 151.2093, y: -33.8688)
sydney.longitude # => 151.2093 (alias for x)
sydney.latitude  # => -33.8688 (alias for y)

# Vector (CIP-200) — coordinate_type: :float, :float32, :integer, :integer32, :integer16, :integer8
embedding = Relate::Vector.new(:float, [0.1, 0.2, 0.3])
embedding.dimension # => 3
```

Note on `:float32` vectors: Relate enforces exact coordinate representation, so passing a Ruby `Float` that cannot be represented exactly as an IEEE-754 32-bit float raises `Relate::DataError`. Use `:float` for arbitrary 64-bit Ruby floats, or construct `:float32` vectors in Cypher with `vector([...], n, FLOAT32)`.

## Transactions

### Block-scoped transactions

`conn.transaction` starts a transaction, yields the connection, commits if the block returns normally, and rolls back if an exception is raised:

```ruby
conn.transaction do |tx|
  tx.query("CREATE (:Account {id: 1, balance: 100})")
  tx.query("CREATE (:Account {id: 2, balance: 50})")
end
```

### Explicit transactions and bookmarks

```ruby
conn.begin_transaction # alias: begin
conn.in_transaction?   # => true

begin
  conn.query("CREATE (:Item {sku: 'A1'})")
  bookmark = conn.commit # => "relate:4" (nil if the transaction had no writes)
rescue StandardError
  conn.rollback if conn.in_transaction?
  raise
end
```

### Handling write conflicts

When two connections modify conflicting data concurrently, `commit` raises `Relate::TransactionError` with `error.retryable? == true`:

```ruby
attempts = 0
begin
  conn.transaction do |tx|
    tx.query("MATCH (c:Counter {id: 1}) SET c.value = c.value + 1")
  end
rescue Relate::TransactionError => e
  attempts += 1
  retry if e.retryable? && attempts < 5
  raise
end
```

## Connection Settings and Safety Controls

### Namespaces

Switch the active namespace on a connection with `namespace=` (alias `set_namespace`):

```ruby
conn.namespace = "system"
conn.query("SHOW DATABASES").data
conn.namespace = "neo4j"
```

### Access mode

Restrict a connection to read-only queries with `access_mode=` (alias `set_access_mode`):

```ruby
conn.access_mode = :read  # :read or :write
conn.query("CREATE (:Blocked)") # raises Relate::OperationalError
```

### Statement timeout

Set a per-statement timeout in seconds with `statement_timeout=` (alias `set_statement_timeout`). Pass `nil` to clear it:

```ruby
conn.statement_timeout = 1.5
conn.statement_timeout # => 1.5
conn.statement_timeout = nil
```

If a query exceeds the timeout, Relate raises `Relate::TimeoutError`.

### Durability and checkpoints

Call `db.checkpoint` (or `db.flush` / `conn.flush`) to compact WAL records into a Parquet snapshot.

## Error Handling

All exceptions inherit from `Relate::Error < StandardError`:

```text
Relate::Error
├── Relate::ResultNotSingleError  (#row_count)
└── Relate::DatabaseError
    ├── Relate::SyntaxError
    ├── Relate::ParameterError
    ├── Relate::DataError
    ├── Relate::ConstraintError
    ├── Relate::ProcedureError
    ├── Relate::NotSupportedError
    ├── Relate::InternalError
    └── Relate::OperationalError
        ├── Relate::TimeoutError
        ├── Relate::TransactionError
        └── Relate::ClosedError
```

Every `Relate::Error` preserves structured metadata from the Relate engine:

```ruby
begin
  conn.query("MATCH (n RETURN n")
rescue Relate::SyntaxError => e
  e.message    # => error description
  e.kind       # => "SyntaxError"
  e.tck_class  # => "SyntaxError"
  e.code       # => "Neo.ClientError.Statement.SyntaxError" (alias: neo4j_code)
  e.gql_status # => "42N06"
  e.stage      # => "compile"
  e.retryable? # => false (alias: retriable?)
end
```

## Threading and GVL

Blocking database operations (`Database.open`, `query`, `commit`, `rollback`, `checkpoint`, `close`) release Ruby's GVL while executing in Rust. Multi-threaded servers (such as Puma or Sidekiq) can share a single `Relate::Database` handle across threads, with one `Relate::Connection` per thread.

## Development

Install pinned toolchains (`mise.toml` specifies Ruby 4.0 and Rust 1.99.1) and run the test and lint suites:

```bash
mise install
mise run test
mise run lint
```

Generate local YARD documentation:

```bash
bundle exec yard doc
```

## License

Apache-2.0
