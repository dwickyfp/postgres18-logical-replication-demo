# PostgreSQL 18 Warehouse & Replication Demo

This repository shows how PostgreSQL 18 evolves from a pure OLTP workhorse into a warehouse-ready platform with real-time logical replication. The project provisions a publisher–subscriber pair, highlights new database features such as UUIDv7 and virtual generated columns, and walks through a minimal analytics pipeline.

## Why PostgreSQL 18
- `uuidv7` creates time-ordered identifiers that keep b-tree indexes hot for large fact tables.
- Virtual generated columns let you derive metrics (monthly buckets, totals) without materializing them on disk.
- `RETURNING OLD/NEW` in DML simplifies auditing and debugging of ETL-style updates.
- Parallel logical apply is now the default, so subscribers catch up faster during large initial loads.
- `idle_replication_slot_timeout` protects the publisher from WAL bloat when downstream systems disappear.

## Repository Layout
- `docker-compose.yml` spins up `pg18_pub` (publisher) and `pg18_sub` (subscriber) containers with warehouse-friendly tuning.
- `script-pub.sql` gathers the publisher-side schema, publication.
- `script-sub.sql` collects the subscriber-side subscription commands and verification queries.

## Prerequisites
- Docker Engine 24+ and the Docker Compose plugin.
- `psql` for running SQL snippets inside the containers.
- Roughly 4 GB of free RAM so the shared buffer and parallel settings in the compose file fit comfortably.

## Quick Start
1. **Start the containers**
   ```bash
   docker compose up -d
   ```
2. **Connect to the publisher (`pg18_pub`)**
   ```bash
   docker compose exec pg18_pub psql -U admin -d analytics
   ```
3. **Create the schema and publication** (copy/paste from `script-pub.sql`):
   ```sql
   CREATE SCHEMA IF NOT EXISTS retail;

   CREATE TABLE retail.customers (
     customer_id uuid PRIMARY KEY DEFAULT uuidv7(),
     full_name   text NOT NULL,
     email       text UNIQUE
   );

   CREATE TABLE retail.orders (
     order_id     uuid PRIMARY KEY DEFAULT uuidv7(),
     customer_id  uuid NOT NULL REFERENCES retail.customers(customer_id),
     order_ts     timestamptz NOT NULL DEFAULT now(),
     unit_price   numeric(12,2) NOT NULL,
     quantity     integer NOT NULL CHECK (quantity > 0),
     total_amount numeric(14,2) GENERATED ALWAYS AS (unit_price * quantity) VIRTUAL,
     month_bucket date           GENERATED ALWAYS AS (date_trunc('month', order_ts)::date) VIRTUAL
   );

   CREATE PUBLICATION pub_retail FOR TABLE retail.customers, retail.orders;
   ```
4. **Seed sample data on the publisher**
   ```sql
   INSERT INTO retail.customers(full_name, email)
   VALUES ('Ayu Kartika', 'ayu@example.com'),
          ('Budi Santoso', 'budi@example.com')
   RETURNING 'NEW' AS which, customer_id, full_name, email;

   UPDATE retail.customers
   SET full_name = 'Budi S.'
   WHERE email = 'budi@example.com'
   RETURNING 'OLD' AS which_old, OLD.full_name, 'NEW' AS which_new, NEW.full_name;
   ```
5. **Create the subscription on the subscriber (`pg18_sub`)**
   ```bash
   docker compose exec pg18_sub psql -U admin -d analytics
   ```
   Then run:
   ```sql
   CREATE SUBSCRIPTION sub_retail
   CONNECTION 'host=pg18_pub port=5432 dbname=analytics user=admin password=pubpass'
   PUBLICATION pub_retail
   WITH (copy_data = true);
   ```
   If you prefer piping a file from the host: `docker compose exec -T pg18_sub psql -U admin -d analytics < script-sub.sql`.
6. **Validate replication**
   ```sql
   SELECT subname, status, received_lsn, latest_end_time
   FROM pg_stat_subscription;

   SELECT o.order_id, c.full_name, o.unit_price, o.quantity, o.total_amount, o.month_bucket
   FROM retail.orders o
   JOIN retail.customers c USING (customer_id)
   ORDER BY o.order_ts DESC
   LIMIT 5;
   ```

## Demo Flow
- Insert new orders on the publisher:
  ```sql
  INSERT INTO retail.orders(customer_id, unit_price, quantity)
  SELECT customer_id, 149000, 4
  FROM retail.customers WHERE email = 'ayu@example.com'
  RETURNING 'NEW' AS which, order_id, total_amount;
  ```
- Query the subscriber immediately to confirm near real-time apply.
- Explore richer execution insights with PostgreSQL 18’s enhanced `EXPLAIN`:
  ```sql
  EXPLAIN (ANALYZE, VERBOSE)
  SELECT c.full_name, sum(o.total_amount)
  FROM retail.orders o
  JOIN retail.customers c USING (customer_id)
  GROUP BY 1;
  ```

## Performance & Maintenance Notes
- Logical replication apply workers are parallel by default; large initial copies finish faster without extra tuning.
- `idle_replication_slot_timeout = '15min'` (set in `docker-compose.yml`) protects the publisher from runaway WAL when subscribers disconnect.
- The memory knobs (`shared_buffers`, `work_mem`, `max_parallel_workers`) in the compose file emulate a warehouse profile—adjust them to match your host capacity.

## Cleanup
```bash
docker compose down -v
```
This stops the containers and removes the persisted volumes.

## Next Steps
1. Point a BI tool (Superset, Metabase) at the subscriber to visualize the replicated warehouse tables.
2. Extend the schema with more generated columns or materialized views to model downstream marts.
3. Add monitoring (pg_stat_statements, pglogical views) to observe replication lag in production-like scenarios.
