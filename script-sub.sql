CREATE SCHEMA IF NOT EXISTS retail;

CREATE TABLE retail.customers (
  customer_id uuid PRIMARY KEY DEFAULT uuidv7(),
  full_name   text NOT NULL,
  email       text UNIQUE
);

CREATE TABLE retail.orders (
  order_id     uuid PRIMARY KEY DEFAULT uuidv7(),
  customer_id  uuid NOT NULL REFERENCES retail.customers(customer_id),
  order_ts     timestamp NOT NULL DEFAULT now(),   -- <== tanpa TZ
  unit_price   numeric(12,2) NOT NULL,
  quantity     integer NOT NULL CHECK (quantity > 0),

  -- aman/immutable: make_date(extract(year), extract(month), 1)
  month_bucket date GENERATED ALWAYS AS (
    make_date(
      extract(year  from order_ts)::int,
      extract(month from order_ts)::int,
      1
    )
  ) VIRTUAL,

  -- aman/immutable: murni aritmetika
  total_amount numeric(14,2) GENERATED ALWAYS AS (unit_price * quantity) VIRTUAL
);

CREATE SUBSCRIPTION sub_retail
CONNECTION 'host=pg18_pub port=5432 dbname=analytics user=admin password=pubpass'
PUBLICATION pub_retail
WITH (copy_data = true);  -- salin data awal, lalu stream perubahan

SELECT o.order_id, c.full_name, o.unit_price, o.quantity, o.total_amount, o.month_bucket
FROM retail.orders o
JOIN retail.customers c USING (customer_id)
ORDER BY o.order_ts DESC
LIMIT 5;

 