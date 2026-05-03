# Fuel Station Network: Database Design (PostgreSQL)

A relational database for a multi-country fuel retail network. The schema covers countries, cities, addresses, stations, staff, tanks, fuel deliveries, price history, B2B customers, and sales transactions. Business rules are enforced at the database level rather than in application code.

Built with **PostgreSQL**.

## Repository contents

| File | Description |
| --- | --- |
| `FuelStationNetwork_Scripts.sql` | Full DDL plus seed data, functions, view, and roles. Runs end-to-end on a clean PostgreSQL database. |
| `FuelStationNetwork_ConceptModel.png` | Conceptual ER diagram (high-level entities and relationships). |
| `FuelStationNetwork_LogicalModel.png` | Logical ER diagram (tables, columns, keys, constraints). |
| `FuelStationNetwork_descriptions.pdf` | Per-table documentation: field descriptions, relationships, constraints, and database logic. Previews inline on GitHub. |

## Highlights

- **Normalized to 3NF**, with one deliberate denormalization (`sale.fuel_station_id`) to support cross-table integrity rules.
- **Composite foreign keys** make sure a sale's cashier and the tank being drawn from belong to the same station. This is enforced by the schema rather than the application.
- **Price history** in `station_fuel_price` keeps every price change instead of overwriting, so historical sales can always be reconciled against the price that was active at the time.
- **Generated column** for `sale.total_price` (`quantity_sold * unit_price`), so totals can never be inconsistent with their inputs.
- **Soft-delete on staff** (`active` flag) so historical sales never lose their cashier reference.
- **CHECK constraints** prevent negative tanks, over-capacity tanks, negative prices, and discounted prices that exceed the regular price.
- **Idempotent seed data**: every `INSERT` block is wrapped in its own transaction and uses `ON CONFLICT DO NOTHING` (or a `NOT EXISTS` guard), so the script can be re-run safely.
- **Role-based access**: a group role (`fuel_retail_readonly`) holds the read privileges and `ALTER DEFAULT PRIVILEGES` extends them to future tables. A per-person login role inherits the privileges via `GRANT`.

## Diagrams

### Conceptual model

![Conceptual model](FuelStationNetwork_ConceptModel.png)

### Logical model

![Logical model](FuelStationNetwork_LogicalModel.png)

## Schema overview

The schema lives in `fuel_retail` and contains 13 tables, grouped by purpose:

- **Reference / dictionary tables**: `country`, `staff_position`, `payment_method`, `fuel_type`, `currency`, `supplier`
- **Location tables**: `city`, `address`
- **Core entities**: `customer`, `fuel_station`, `staff`, `station_fuel` (one tank = one fuel type at one station)
- **Operational events**: `replenishment` (deliveries), `station_fuel_price` (price history), `sale` (transactions)

`station_fuel` doubles as the associative table for the many-to-many relationship between `fuel_station` and `fuel_type`, and also carries the per-tank quantity and capacity.

## Database logic

### Functions

- **`update_customer_field(p_customer_id, p_column_name, p_new_value)`**: a generic single-column updater for the customer table. Whitelisted columns only (`customer_name`, `tin_number`, `customer_email`); PK / FK / audit columns are rejected. Touches `updated_at` automatically.
- **`add_sale(...)`**: records a sale and decrements the tank in one transaction. Validates the payment method, that the station sells the requested fuel, that the staff member works at that station, the optional B2B customer, and tank stock up front. If any check fails the function refuses to insert, so the tank and the sale table stay consistent.

### View

- **`v_latest_quarter_sales_analytics`**: per-station / per-fuel KPIs for the most recent calendar quarter present in the `sale` table. The view is self-rebasing because a CTE picks the quarter from `MAX(sale_datetime)`, so as new sales arrive the reported quarter advances automatically. B2B and walk-in revenue are split with `FILTER (WHERE customer_id IS ...)` instead of an extra join.

### Roles

- **`fuel_retail_readonly`**: a group role (`NOLOGIN`) holding `CONNECT`, `USAGE`, and `SELECT`. `ALTER DEFAULT PRIVILEGES` extends `SELECT` to any table created in the schema later.
- **`manager_staff_6`**: a login role for an individual staff member, granted membership of `fuel_retail_readonly`. Capped at 5 concurrent sessions.

## Running the script

1. Create a database:
   ```sql
   CREATE DATABASE fuel_station_network;
   ```
2. Connect to it (e.g. via `psql` or pgAdmin).
3. Run `FuelStationNetwork_Scripts.sql`. The script creates the schema, all tables, seeds reference and operational data, defines the functions and the view, and creates the roles.
4. The script is safe to re-run because every `INSERT` is idempotent.

## Sample query

```sql
-- top-revenue station/fuel combinations in the most recent quarter
SELECT station_name, fuel_name, currency_code, total_revenue
FROM fuel_retail.v_latest_quarter_sales_analytics
ORDER BY total_revenue DESC
LIMIT 10;
```

```sql
-- record a walk-in sale (function validates and decrements the tank atomically)
SELECT fuel_retail.add_sale(
    p_method_name   => 'Cash',
    p_station_name  => 'Orlen Warsaw Central',
    p_fuel_name     => 'Diesel',
    p_staff_email   => 'tomasz.lewandowski@orlen.pl',
    p_quantity_sold => 40.000,
    p_unit_price    => 6.59
);
```
