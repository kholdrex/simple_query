# Changelog

All notable changes to this project are documented in this file.

## [0.7.0] - 2026-12-27

### Breaking
- Requires Ruby 3.2+ and ActiveRecord 7.2+. Ruby 2.7–3.1 and ActiveRecord 7.0–7.1 are end-of-life; 0.6.0 is the last release that supports them.
- Builders are immutable. Every chained method returns a new builder and leaves the receiver unchanged, so one base query can be branched safely. Previously `base.where(a: 1)` and `base.where(a: 2)` both modified `base`, and each branch ran with both conditions. Code that called chain methods only for their side effect must use the returned builder.
- `simple_scope` uses the builder its body returns, like an ActiveRecord scope. A body with several statements must chain them (`where(a: 1).where(b: 2)`). A body that returns something other than a builder, such as `nil` from a skipped condition, leaves the query unchanged.
- Result values are type cast like ActiveRecord's `pluck`: by the selected attribute's type, then by the model attribute with the same name, then by the type the database reports. Previously values came straight from the driver, so the same query returned different values per adapter; for example, SQLite returned `1` for booleans and strings for dates and times. `execute`, `lazy_execute`, `stream_each`, and read models all return the same cast values.
- `stream_each` reads rows as arrays, like `execute`. Struct results with a repeated column name, such as `select("users.id", "companies.id")`, now raise `ArgumentError` in `stream_each` as they already did in `execute`, instead of keeping the last value. Alias repeated names; read models still take the last column with a repeated name.

### Changed
- String values in string columns are returned as the driver gives them, without the extra copy `pluck` makes; other values in those columns, such as `select("123 AS name")`, are cast to strings.
- CI now tests Ruby 3.2, 3.3, 3.4, and 4.0 with ActiveRecord 7.2, 8.0, and 8.1.
- Local development requires sqlite3 2.9.5+, which fixes a use-after-free.

### Fixed
- `select` accepts Arel attributes such as `Company.arel_table[:name]`; previously it raised `ArgumentError`.

## [0.6.0] - 2026-09-29

### Breaking
- `simple_scope` now validates positional argument counts before invoking scope bodies. Calls that previously relied on Ruby's lenient `Proc` argument handling now raise a named `ArgumentError` when too few or too many positional arguments are provided.
- `bulk_update` now raises `ArgumentError` when the query has joins, `limit`/`offset`, or `group`/`having`. Previously these were silently dropped and the update hit every row matching the `where` conditions.

### Changed
- ActiveRecord 8.0 is now included in the PostgreSQL/MySQL CI matrix on Ruby 3.2.
- ActiveRecord 8.1 is now supported and tested in CI on Ruby 3.2+.
- CI Gemfiles pin each ActiveRecord minor version, so every matrix job tests the version it is named after.
- `simple_scope` now rejects invalid scope bodies at definition time.
- README safety guidance now gives explicit allowlist and placeholder examples for trusted SQL fragment escape hatches.
- README safety guidance now clarifies `LIKE` placeholder quoting, with specs documenting trusted raw `where` strings as escape hatches.
- README benchmark guidance now shows how to capture reproducible benchmark JSON and environment metadata artifacts.
- Benchmark harness regression specs now guard JSON artifact shape and environment config parsing.
- Benchmark JSON metadata now includes Git revision, dirty-checkout state, Ruby platform, Bundler version, and exported `BENCHMARK_*` settings.

### Fixed
- PostgreSQL `stream_each` now closes a declared cursor before rollback when row processing fails and attempts cursor cleanup before rollback on fetch failures.
- Reusing a builder after changing the selected result shape now returns Struct rows with the correct members instead of reusing a stale Struct class.
- Unsupported `stream_each` adapters now raise `SimpleQuery::UnsupportedAdapterError` with the adapter name instead of a generic runtime error.
- Hash `where` conditions with array values now generate `IN (...)` instead of `= NULL`, which silently matched no rows. Range values generate `BETWEEN`. PostgreSQL array and range columns still compare by equality.
- Chaining more than one raw SQL or placeholder `where` condition no longer raises `NoMethodError`; combined conditions are parenthesized.
- `having` now accepts hash, placeholder, and raw string conditions like `where`.
- PostgreSQL `stream_each` no longer commits the caller's open transaction. It only opens its own transaction when none is active.
- PostgreSQL `stream_each` now closes its cursor and ends its own transaction when the caller leaves the block early with `break` or `return`.
- Queries now run on the model's own connection instead of `ActiveRecord::Base.connection`. Models on another database (`connects_to` or `establish_connection`) previously had `execute`, `bulk_update`, and `stream_each` sent to the primary database, with quoting and SQL dialect taken from it.
- `Arel.sql` conditions with bind values (ActiveRecord 7.1+) now have their values inlined instead of sending unbound placeholders.
- MySQL `stream_each` now frees the streaming result when the block raises or the caller breaks out early, so the connection can run the next query.
- `bulk_update` now quotes the table name.
- `last_by` now returns the last value over the whole result instead of the current row's value.
- `group_concat` now quotes the separator.

## [0.5.0] - 2025-08-29

### Added
- **Enhanced Aggregation Support**: Comprehensive aggregation methods for improved developer experience
  - Basic aggregations: `count`, `sum`, `avg`, `min`, `max`
  - Statistical functions: `variance`, `stddev`
  - Database-specific functions: `group_concat` (MySQL/PostgreSQL/SQLite compatible)
  - Advanced features: `stats` method for comprehensive column statistics
  - Custom aggregations via `custom_aggregation` method
  - All aggregation methods support custom aliases
  - Automatic alias sanitization for complex column names (e.g., `companies.revenue` → `companies_revenue`)
- **Aggregation DSL**: Fluent interface for chaining aggregations with other query methods
- **Comprehensive Test Coverage**: Full test suite for aggregation functionality
- **Enhanced Documentation**: Detailed aggregation guide with examples

### Changed
- **Query Building**: Updated builder to seamlessly integrate aggregations with SELECT clauses
- **SQL Generation**: Improved handling of mixed regular selects and aggregations
- **Type Definitions**: Updated RBS signatures to include new aggregation methods

### Performance
- **Database-Level Aggregations**: All calculations performed at the database level for optimal performance
- **Memory Efficiency**: Aggregations use minimal memory compared to loading full record sets

## [0.4.0] - 2025-03-17

### Added
- **MySQL Streaming**: `stream_each` now supports MySQL (via `mysql2` gem’s streaming mode) in addition to PostgreSQL cursors.
- **Multi-DB Performance**: Officially tested and benchmarked on both Postgres and MySQL, showing significant speed and memory savings vs. ActiveRecord.
- **Memory Profiling**: Documented memory usage comparisons, demonstrating up to ~50% fewer allocations in `stream_each` vs `find_each`.
- **Enhanced Bulk Update**: Additional benchmarks for `.bulk_update` show 10–25% faster updates than `update_all` in large datasets.
- **Improved README**: Updated Performance section with streaming benchmarks, memory usage stats, and multi-DB coverage.

### Changed
- **Refactored** streaming logic into separate modules (`PostgresStream`, `MysqlStream`) for cleaner DB-specific code.
- **Loosen** tests for quoting, ensuring MySQL’s backticks and Postgres’s double quotes both pass with minimal overhead.

## [0.3.2] - 2025-02-28

### Added
- **Extended Join Types**
  - Introduced `.left_join`, `.right_join`, and `.full_join` DSL methods, each calling the existing `.join(..., type: ...)` under the hood.
  - Fallback logic for older Arel versions that do not define `RightOuterJoin`, `FullOuterJoin`. In those cases, SimpleQuery uses either a raw approach or reverts to `INNER JOIN` (for Right/Full).
- **Improved DSL Consistency**
  - Users can now specify more precise join behaviors (LEFT OUTER, RIGHT OUTER, FULL OUTER) without manual `type: :left` arguments.

### Notes
- This version remains backward-compatible with previous 0.3.x versions.
- Database / Arel support for `RIGHT` or `FULL` join may be limited in MySQL < 8.x or older frameworks. SimpleQuery will gracefully fallback to `INNER JOIN` if the underlying Arel node is undefined.

---

## [0.3.1] - 2025-02-26

### Added
- **Placeholder-Based Conditions**
  - Introduced support for **ActiveRecord-style** placeholders in `.where`:
    ```ruby
      where(["email = ?", "test@example.com"])
      where(["name LIKE :name", { name: "%Bob%" }])
    ```
  - Internally uses `sanitize_sql_array` for safe SQL quoting.
  - New RSpec tests verify both **positional** (`?`) and **named** (`:name`) placeholders.

### Notes
- This is a **minor** update to `0.3.0`, preserving backwards compatibility.
- See the README’s “Placeholder-Based Conditions” section for usage examples.

---

## [0.3.0] - 2025-02-25

### Added
- **Named Scopes Support**
    - Introduced a `simple_scope` class method to define **parameterless** or **parameterized** scopes directly in your models.
    - Updated `Builder` to recognize scope calls via `method_missing`, enabling scope chaining (e.g., `User.simple_query.active.admins`) similar to ActiveRecord scopes.
    - Provided new RSpec tests confirming parameterless, parameterized, and chained scopes.

### Notes
- This release is **backward-compatible** with 0.2.x, requiring no changes to existing queries. Users can optionally adopt scopes for cleaner, reusable query logic.

---

## [0.2.0] - 2025-02-21

### Added
- **Modular Clause Classes**: Extracted query-building logic for WHERE, JOIN, ORDER, DISTINCT, LIMIT/OFFSET, and GROUP/HAVING into dedicated classes. This refactoring improves maintainability and testability.
- **Optimized Custom Read Models**: Implemented array-based row processing to greatly reduce per-row overhead. This enhancement allows custom read models to approach Struct-level performance on large datasets.
- **Configuration Option for Auto-Inclusion**: Introduced a configuration system that lets users opt in to automatically include `SimpleQuery` into `ActiveRecord::Base`. By default, auto-inclusion is disabled, so users can choose to include it manually if desired.
- **CI Matrix Enhancements**: Updated GitHub Actions workflow to test across multiple Ruby versions and ActiveRecord versions using multiple Gemfiles. Exclusions have been added for unsupported Ruby/ActiveRecord combinations to ensure a stable CI build.

### Changed
- **Builder Refactoring**: The `SimpleQuery::Builder` class has been refactored to delegate clause handling to the new modular clause classes and use optimized instantiation for read models.
- **Test Suite**: Expanded test coverage with dedicated specs for each clause class (WHERE, JOIN, ORDER, DISTINCT, LIMIT/OFFSET, GROUP/HAVING) as well as integration tests in the builder.

### Fixed
- **Compatibility Issues**: Resolved issues with ActiveRecord by excluding problematic combinations in the CI matrix and adjusting migration/table creation code for older ActiveRecord versions.

---

**Note**: If you’re upgrading from `0.2.x` to `0.3.0`, simply `bundle update simple_query` (or update your Gemfile) and enjoy the new named scopes feature while retaining all existing functionality. For more details, see the [README](./README.md) or the updated documentation sections on named scopes.
