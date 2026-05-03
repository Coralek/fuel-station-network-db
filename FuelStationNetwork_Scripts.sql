-- to create database used: CREATE DATABASE fuel_station_network

-- to crate schema used:
CREATE SCHEMA IF NOT EXISTS fuel_retail;


-- parent reference (lookup) tables

CREATE TABLE IF NOT EXISTS fuel_retail.country
(
	country_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, 
	country_name VARCHAR(64) NOT NULL UNIQUE -- 64 chars covers the longest official country name comfortably
);

CREATE TABLE IF NOT EXISTS fuel_retail.staff_position 
(
	staff_position_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	position_name VARCHAR(64) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS fuel_retail.payment_method 
(
	payment_method_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	method_name VARCHAR(32) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS fuel_retail.fuel_type
(
	fuel_type_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fuel_name VARCHAR(64) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS fuel_retail.currency
(
	currency_id SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- SMALLINT is enough: the global ISO 4217 list is well under 32k codes
	currency_code CHAR(3) NOT NULL UNIQUE, -- ISO 4217 codes are always exactly three letters, so CHAR(3) fits
	currency_name VARCHAR(64) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS fuel_retail.supplier
(
	supplier_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	supplier_name VARCHAR(128) NOT NULL UNIQUE,
	supplier_email VARCHAR(256) NOT NULL UNIQUE, -- 256 chars matches the practical RFC 5321/5322 local-part + domain limit
	phone_number VARCHAR(32), -- phone is optional because not every B2B contact provides one
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);


-- second-level parent tables (depend on the dictionaries above)

CREATE TABLE IF NOT EXISTS fuel_retail.city
(
	city_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	country_id BIGINT NOT NULL,
	city_name VARCHAR(128) NOT NULL,
	CONSTRAINT city_country_id_fk FOREIGN KEY (country_id) REFERENCES fuel_retail.country (country_id),
	CONSTRAINT city_country_id_city_name_uq UNIQUE (country_id, city_name) -- city name is unique only within its country
);

CREATE TABLE IF NOT EXISTS fuel_retail.address
(
	address_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	city_id BIGINT NOT NULL,
	address_line1 VARCHAR(256) NOT NULL,
	address_line2 VARCHAR(256) NOT NULL DEFAULT '', -- address_line2 is logically optional, but stored as NOT NULL DEFAULT '' so it can participate in the UNIQUE constraint below without the "NULLs are distinct" trap
	district VARCHAR(128), -- district is informational only and not always known
	postal_code VARCHAR(16) NOT NULL, -- 16 chars covers every postal-code format
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	CONSTRAINT address_city_id_fk FOREIGN KEY (city_id) REFERENCES fuel_retail.city (city_id),
	CONSTRAINT address_city_id_line1_line2_postal_code_uq UNIQUE (city_id, address_line1, address_line2, postal_code) -- the four-column UNIQUE prevents seeding the exact same address twice
);

CREATE TABLE IF NOT EXISTS fuel_retail.customer
(
	-- B2B customers only; walk-in/private buyers are represented in sale table by leaving sale.customer_id NULL
	customer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	address_id BIGINT NOT NULL,
	customer_name VARCHAR(128) NOT NULL,
	tin_number VARCHAR(32) NOT NULL UNIQUE, -- tax identification number is the natural business key and the value the cashier looks the customer up by, so it must be UNIQUE
	customer_email VARCHAR(256) UNIQUE, -- email is optional, some customers don't share one, but if present it must be unique
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	CONSTRAINT customer_address_id_fk FOREIGN KEY (address_id) REFERENCES fuel_retail.address (address_id)
);

CREATE TABLE IF NOT EXISTS fuel_retail.fuel_station
(
	fuel_station_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	address_id BIGINT NOT NULL,
	currency_id SMALLINT NOT NULL, -- storing the per-station currency here means every sale at this station reports revenue in that currency
	station_name VARCHAR(128) NOT NULL UNIQUE, -- unique business identifier
	station_email VARCHAR(256) NOT NULL UNIQUE, -- unique business identifier
	phone_number VARCHAR(32),
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	CONSTRAINT fuel_station_address_id_fk FOREIGN KEY (address_id) REFERENCES fuel_retail.address (address_id),
	CONSTRAINT fuel_station_currency_id_fk FOREIGN KEY (currency_id) REFERENCES fuel_retail.currency (currency_id)
);


-- child tables (operational data: staff, tanks, deliveries, prices, sales)

CREATE TABLE IF NOT EXISTS fuel_retail.staff
(
	staff_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	staff_position_id BIGINT NOT NULL,
	address_id BIGINT NOT NULL,
	fuel_station_id BIGINT NOT NULL, -- each staff member belongs to exactly one station
	first_name VARCHAR(64) NOT NULL,
	last_name VARCHAR(64) NOT NULL, 
	staff_email VARCHAR(256) NOT NULL UNIQUE, -- email is the login-style identifier used by add_sale() to look the cashier up, so it must be unique
	phone_number VARCHAR(32),
	active BOOLEAN NOT NULL DEFAULT TRUE, -- instead of removing a staff row (which would break historical sale FKs), set active = FALSE
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	CONSTRAINT staff_staff_position_id_fk FOREIGN KEY (staff_position_id) REFERENCES fuel_retail.staff_position (staff_position_id),
	CONSTRAINT staff_address_id_fk FOREIGN KEY (address_id) REFERENCES fuel_retail.address (address_id),
	CONSTRAINT staff_fuel_station_id_fk FOREIGN KEY (fuel_station_id) REFERENCES fuel_retail.fuel_station (fuel_station_id),
	CONSTRAINT staff_fuel_station_id_staff_id_uq UNIQUE (fuel_station_id, staff_id) -- composite UNIQUE exists purely to be the target of the composite FK in sale table, which guarantees a sale's staff really works at the sale's station, staff_id alone is already unique (PK)
);

-- station_fuel: a single tank (one fuel type at one station).
CREATE TABLE IF NOT EXISTS fuel_retail.station_fuel
(
	station_fuel_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fuel_station_id BIGINT NOT NULL,
	fuel_type_id BIGINT NOT NULL,
	current_quantity NUMERIC(8,3) NOT NULL DEFAULT 0, -- NUMERIC(8,3) = up to 99 999.999 litres, 3 decimal places match the millilitre precision used on dispensers, defaults to 0 because a new tank starts empty
	tank_capacity NUMERIC(8,3) NOT NULL,
	CONSTRAINT station_fuel_fuel_station_id_fk FOREIGN KEY (fuel_station_id) REFERENCES fuel_retail.fuel_station (fuel_station_id),
	CONSTRAINT station_fuel_fuel_type_id_fk FOREIGN KEY (fuel_type_id) REFERENCES fuel_retail.fuel_type (fuel_type_id),
	CONSTRAINT station_fuel_fuel_station_id_fuel_type_id_uq UNIQUE (fuel_station_id, fuel_type_id), -- a station has at most one tank per fuel type
	CONSTRAINT station_fuel_fuel_station_id_station_fuel_id_uq UNIQUE (fuel_station_id, station_fuel_id), -- needed as the target of the composite FK in sale table so the sale's tank and station agree
	CONSTRAINT station_fuel_current_quantity_ck CHECK (current_quantity >= 0), -- tanks can't go negative
	CONSTRAINT station_fuel_tank_capacity_ck CHECK (tank_capacity > 0), -- tank with zero capacity makes no sense
	CONSTRAINT station_fuel_current_quantity_tank_capacity_ck CHECK (current_quantity <= tank_capacity) -- tanks can't go above their capacity
);

-- replenishment: a fuel delivery from a supplier into one tank
CREATE TABLE IF NOT EXISTS fuel_retail.replenishment
(
	replenishment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	supplier_id BIGINT NOT NULL,
	station_fuel_id BIGINT NOT NULL,
	quantity_received NUMERIC(8,3) NOT NULL, -- same precision/scale as the tank itself
	delivery_datetime TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, -- defaults to "now" so live deliveries can be inserted with just the IDs
	CONSTRAINT replenishment_supplier_id_fk FOREIGN KEY (supplier_id) REFERENCES fuel_retail.supplier (supplier_id),
	CONSTRAINT replenishment_station_fuel_id_fk FOREIGN KEY (station_fuel_id) REFERENCES fuel_retail.station_fuel (station_fuel_id),
	CONSTRAINT replenishment_quantity_received_ck CHECK (quantity_received > 0) -- A delivery of zero litres is not a real event
);

-- station_fuel_price: price history per tank 
-- old rows are kept so historic sales can still be reconciled against the price that was active then
CREATE TABLE IF NOT EXISTS fuel_retail.station_fuel_price
(
	station_fuel_price_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	station_fuel_id BIGINT NOT NULL,
	regular_price NUMERIC(6,2) NOT NULL, -- NUMERIC(6,2) = up to 9 999.99, comfortably covers prices
	discounted_price NUMERIC(6,2), -- discounted price is optional — only stations running a promo set it
	effective_from TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, -- "active from" timestamp; the active row is the one with the latest effective_from <= now
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	CONSTRAINT station_fuel_price_station_fuel_id_fk FOREIGN KEY (station_fuel_id) REFERENCES fuel_retail.station_fuel (station_fuel_id),
	CONSTRAINT station_fuel_price_station_fuel_id_effective_from_uq UNIQUE (station_fuel_id, effective_from), -- two price rows for the same tank cannot start at the exact same moment
	CONSTRAINT station_fuel_price_regular_price_ck CHECK (regular_price >= 0), -- prices must be non-negative
	CONSTRAINT station_fuel_price_discounted_price_ck CHECK (discounted_price IS NULL OR discounted_price >= 0), -- prices must be non-negative
	CONSTRAINT station_fuel_price_discounted_price_regular_price_ck CHECK (discounted_price IS NULL OR discounted_price <= regular_price) -- a discount, if present, can't exceed the regular price
);

-- sale: one fueling transaction
CREATE TABLE IF NOT EXISTS fuel_retail.sale
(
	sale_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	payment_method_id BIGINT NOT NULL,
	fuel_station_id BIGINT NOT NULL, -- storing it here is what lets the two composite FKs below force the staff and the tank to belong to the same station
	station_fuel_id BIGINT NOT NULL,
	customer_id BIGINT, -- NULL = walk-in/private buyer (no business record); NOT NULL = B2B customer
	staff_id BIGINT NOT NULL,
	quantity_sold NUMERIC(7,3) NOT NULL, -- NUMERIC(7,3) = up to 9 999.999 L per single transaction, enough for truck refuelling
	unit_price NUMERIC(6,2) NOT NULL, -- snapshot of the price at the moment of sale, intentionally not a FK to station_fuel_price so historic prices can change without rewriting old sales
	total_price NUMERIC(10,2) GENERATED ALWAYS AS (quantity_sold * unit_price) STORED, -- generated, nobody can write an inconsistent value, NUMERIC(10,2) leaves room for large fleet-card transactions
	was_discounted BOOLEAN NOT NULL DEFAULT FALSE, -- lets the view count discounted sales without joining back to the price table
	sale_datetime TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	CONSTRAINT sale_payment_method_id_fk FOREIGN KEY (payment_method_id) REFERENCES fuel_retail.payment_method (payment_method_id),
	CONSTRAINT sale_fuel_station_id_station_fuel_id_fk FOREIGN KEY (fuel_station_id, station_fuel_id) REFERENCES fuel_retail.station_fuel (fuel_station_id, station_fuel_id), -- the database refuses any sale whose tank or whose cashier doesn't belong to the listed fuel_station_id
	CONSTRAINT sale_customer_id_fk FOREIGN KEY (customer_id) REFERENCES fuel_retail.customer (customer_id),
	CONSTRAINT sale_fuel_station_id_staff_id_fk FOREIGN KEY (fuel_station_id, staff_id) REFERENCES fuel_retail.staff (fuel_station_id, staff_id),
	CONSTRAINT sale_quantity_sold_ck CHECK (quantity_sold > 0), -- quantity must be strictly positive
	CONSTRAINT sale_unit_price_ck CHECK (unit_price >= 0) -- unit_price can be zero (promotion or some benefit)
);

/*
insert data
- each logical group is wrapped in its own BEGIN/COMMIT so a failure in one block doesn't roll back unrelated work, and so the script is easy to re-run partially
- all inserts are idempotent: ON CONFLICT DO NOTHING (or a NOT EXISTS guard for tables without a single conflict target) means re-running this script produces no duplicates
- lookup joins use LOWER(...) on natural names so the seed values don't have to match the dictionary exactly on case
*/

BEGIN;

INSERT INTO fuel_retail.country (country_name)
VALUES
    ('Poland'),
    ('Germany'),
    ('Czech Republic'),
    ('Slovakia'),
    ('Lithuania'),
    ('Ukraine')
ON CONFLICT (country_name) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.staff_position (position_name)
VALUES
    ('Cashier'),
    ('Station Manager'),
    ('Attendant'),
    ('Supervisor'),
    ('Maintenance Technician'),
    ('Trainee')
ON CONFLICT (position_name) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.payment_method (method_name)
VALUES
    ('Cash'),
    ('Credit Card'),
    ('Debit Card'),
    ('Mobile App'),
    ('Fleet Card'),
    ('Fuel Voucher')
ON CONFLICT (method_name) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.fuel_type (fuel_name)
VALUES
    ('Diesel'),
    ('Gasoline 95'),
    ('Gasoline 98'),
    ('LPG'),
    ('Ethanol 85'),
    ('AdBlue')
ON CONFLICT (fuel_name) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.currency (currency_code, currency_name)
VALUES
    ('PLN', 'Polish Zloty'),
    ('EUR', 'Euro'),
    ('CZK', 'Czech Koruna'),
    ('GBP', 'Pound Sterling'),
    ('CHF', 'Swiss Franc'),
    ('HUF', 'Hungarian Forint')
ON CONFLICT DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.supplier (supplier_name, supplier_email, phone_number)
VALUES
    ('PKN Orlen', 'orders@orlen.pl', '+48 22 778 00 00'),
    ('Shell Deutschland', 'b2b@shell.de', '+49 40 6324 0'),
    ('BP Europa', 'supply@bp-europa.com', '+49 234 4980'),
    ('Lotos Group', 'sales@lotos.pl', '+48 58 308 71 11'),
    ('TotalEnergies', 'europe@totalenergies.com', '+33 1 47 44 45 46'),
    ('MOL Group', 'info@molgroup.eu', '+36 1 464 18 00')
ON CONFLICT (supplier_email) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.city (country_id, city_name)
SELECT 
	c.country_id,
	cty.city_name
FROM (
    VALUES
	    ('Poland', 'Warsaw'),
	    ('Poland', 'Krakow'),
	    ('Poland', 'Gdansk'),
	    ('Germany', 'Berlin'),
	    ('Czech Republic', 'Prague'),
	    ('Lithuania', 'Vilnius')
) cty(country_name, city_name) 
INNER JOIN fuel_retail.country c ON LOWER(c.country_name) = LOWER(cty.country_name)
ON CONFLICT (country_id, city_name) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.address (city_id, address_line1, address_line2, district, postal_code)
SELECT
	c.city_id,
	adr.line1,
	adr.line2,
	adr.district,
	adr.postal_code
FROM (
    VALUES
	    ('Warsaw', 'Marszalkowska 100', '', 'Srodmiescie', '00-001'),
	    ('Warsaw', 'Pulawska 45', 'Apt 12', 'Mokotow', '02-515'),
	    ('Warsaw', 'Nowy Swiat 20', '', 'Srodmiescie', '00-497'),
	    ('Krakow', 'Grodzka 10', '', 'Stare Miasto', '31-006'),
	    ('Krakow', 'Florianska 22', 'Apt 3', 'Stare Miasto', '31-019'),
	    ('Gdansk', 'Dluga 5', '', 'Glowne Miasto', '80-831'),
	    ('Gdansk', 'Piwna 18', '', 'Glowne Miasto', '80-831'),
	    ('Berlin', 'Unter den Linden 7', '', 'Mitte', '10117'),
	    ('Berlin', 'Alexanderplatz 1', 'Apt 45', 'Mitte', '10178'),
	    ('Prague', 'Wenceslas Square 12', '', 'Nove Mesto', '110 00'),
	    ('Prague', 'Narodni 30', 'Apt 7', 'Nove Mesto', '110 00'),
	    ('Vilnius', 'Gedimino 25', '', 'Senamiestis', 'LT-01103')
) adr(city_name, line1, line2, district, postal_code)
INNER JOIN fuel_retail.city c ON LOWER(c.city_name) = LOWER(adr.city_name)
ON CONFLICT (city_id, address_line1, address_line2, postal_code) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.customer (address_id, customer_name, tin_number, customer_email)
SELECT
    a.address_id,
    ctr.customer_name,
    ctr.tin_number,
    ctr.email
FROM (
	VALUES
	    ('Warsaw', 'Nowy Swiat 20', '', 'SolutionIT Sp. z o.o.', 'PL5862381248', 'biuro@solutionit.pl'),
	    ('Warsaw', 'Pulawska 45', 'Apt 12', 'ABC Logistics Sp. z o.o.', 'PL5213654897', 'fleet@abclogistics.com'),
	    ('Krakow', 'Florianska 22', 'Apt 3', 'Kowalski Transport S.A.', 'PL6771234567', 'ksiegowosc@kowalski-transport.pl'),
	    ('Gdansk', 'Piwna 18', '', 'Baltic Shipping Sp. z o.o.', 'PL5832456789', NULL::VARCHAR),
	    ('Berlin', 'Alexanderplatz 1', 'Apt 45', 'Mueller GmbH', 'DE812345678', 'rechnungen@mueller-gmbh.de'),
	    ('Prague', 'Narodni 30', 'Apt 7', 'Novak Logistika s.r.o.', 'CZ12345678', 'fakturace@novak-logistika.cz'),
	    ('Vilnius', 'Gedimino 25', '', 'Petrauskas Transportas UAB', 'LT123456789', 'info@petrauskas.lt')
) ctr(city, line1, line2, customer_name, tin_number, email)
INNER JOIN fuel_retail.city c ON LOWER(c.city_name) = LOWER(ctr.city)
INNER JOIN fuel_retail.address a ON LOWER(a.address_line1) = LOWER(ctr.line1) AND
		   a.city_id = c.city_id AND
		   LOWER(a.address_line2) = LOWER(ctr.line2)
ON CONFLICT (tin_number) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.fuel_station (address_id, currency_id, station_name, station_email, phone_number)
SELECT 
	a.address_id,
	cu.currency_id,
	fls.station_name,
	fls.station_email,
	fls.phone_number
FROM (
	VALUES
	    ('Warsaw', 'Marszalkowska 100', 'PLN', 'Orlen Warsaw Central', 'warsaw.central@orlen.pl', '+48 22 100 10 01'),
	    ('Krakow', 'Grodzka 10', 'PLN', 'Lotos Krakow Old Town', 'krakow.oldtown@lotos.pl', '+48 12 200 20 02'),
	    ('Gdansk', 'Dluga 5', 'PLN', 'Orlen Gdansk Marina', 'gdansk.marina@orlen.pl', '+48 58 300 30 03'),
	    ('Berlin', 'Unter den Linden 7', 'EUR', 'Shell Berlin Mitte', 'berlin.mitte@shell.de', '+49 30 400 40 04'),
	    ('Prague', 'Wenceslas Square 12', 'CZK', 'Benzina Prague', 'prague@benzina.cz', '+420 500 500 500'),
	    ('Vilnius', 'Gedimino 25', 'EUR', 'Circle K Vilnius', 'vilnius@circlek.lt', '+370 600 60 060')
) fls(city, line1, currency_code, station_name, station_email, phone_number)
INNER JOIN fuel_retail.city ci ON LOWER(ci.city_name) = LOWER(fls.city)
INNER JOIN fuel_retail.address a ON LOWER(a.address_line1) = LOWER(fls.line1) AND
		   a.city_id = ci.city_id
INNER JOIN fuel_retail.currency cu ON LOWER(cu.currency_code) = LOWER(fls.currency_code)
ON CONFLICT (station_name) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.staff (staff_position_id, address_id, fuel_station_id, first_name, last_name, staff_email, phone_number)
SELECT 
	sp.staff_position_id, 
	a.address_id, 
	fs.fuel_station_id,
    stf.first_name,
    stf.last_name,
    stf.staff_email,
    stf.phone_number
FROM (
	VALUES
	    ('Station Manager', 'Warsaw', 'Pulawska 45', 'Orlen Warsaw Central', 'Tomasz', 'Lewandowski', 'tomasz.lewandowski@orlen.pl', '+48 501 100 200'),
	    ('Cashier', 'Warsaw', 'Pulawska 45', 'Orlen Warsaw Central', 'Katarzyna', 'Wojcik', 'katarzyna.wojcik@orlen.pl', '+48 502 100 300'),
	    ('Cashier', 'Krakow', 'Florianska 22', 'Lotos Krakow Old Town', 'Piotr', 'Kowalczyk', 'piotr.kowalczyk@lotos.pl', '+48 503 200 100'),
	    ('Station Manager', 'Gdansk', 'Piwna 18', 'Orlen Gdansk Marina', 'Magdalena', 'Nowak', 'magdalena.nowak@orlen.pl', '+48 504 300 400'),
	    ('Cashier', 'Berlin', 'Alexanderplatz 1', 'Shell Berlin Mitte', 'Klaus', 'Schmidt', 'klaus.schmidt@shell.de', '+49 171 500 600'),
	    ('Attendant', 'Berlin', 'Alexanderplatz 1', 'Shell Berlin Mitte', 'Anna', 'Weber', 'anna.weber@shell.de', '+49 172 600 700'),
	    ('Cashier', 'Prague', 'Narodni 30', 'Benzina Prague', 'Petr', 'Svoboda', 'petr.svoboda@benzina.cz', '+420 601 234 567'),
	    ('Supervisor', 'Vilnius', 'Gedimino 25', 'Circle K Vilnius', 'Jonas', 'Petrauskas', 'jonas.petrauskas@circlek.lt', '+370 612 34 567')
) stf(position_name, city, line1, station_name, first_name, last_name, staff_email, phone_number)
INNER JOIN fuel_retail.staff_position sp ON LOWER(sp.position_name) = LOWER(stf.position_name)
INNER JOIN fuel_retail.city ci ON LOWER(ci.city_name) = LOWER(stf.city)
INNER JOIN fuel_retail.address a ON LOWER(a.address_line1) = LOWER(stf.line1) AND
		   a.city_id = ci.city_id
INNER JOIN fuel_retail.fuel_station fs ON LOWER(fs.station_name) = LOWER(stf.station_name)
ON CONFLICT (staff_email) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.station_fuel (fuel_station_id, fuel_type_id, current_quantity, tank_capacity)
SELECT 
	fs.fuel_station_id, 
	ft.fuel_type_id,
	stf.current_quantity,
	stf.tank_capacity
FROM (
	VALUES
	    ('Orlen Warsaw Central', 'Diesel', 15000.000, 30000.000),
	    ('Orlen Warsaw Central', 'Gasoline 95', 12000.000, 25000.000),
	    ('Orlen Warsaw Central', 'Gasoline 98', 8000.000, 20000.000),
	    ('Orlen Warsaw Central', 'LPG', 5000.000, 15000.000),
	    ('Lotos Krakow Old Town', 'Diesel', 14500.000, 30000.000),
	    ('Lotos Krakow Old Town', 'Gasoline 95', 11000.000, 25000.000),
	    ('Lotos Krakow Old Town', 'Gasoline 98', 7500.000, 20000.000),
	    ('Orlen Gdansk Marina', 'Diesel', 16000.000, 30000.000),
	    ('Orlen Gdansk Marina', 'Gasoline 95', 13000.000, 25000.000),
	    ('Orlen Gdansk Marina', 'AdBlue', 2500.000, 5000.000),
	    ('Shell Berlin Mitte', 'Diesel', 18000.000, 35000.000),
	    ('Shell Berlin Mitte', 'Gasoline 95', 15000.000, 30000.000),
	    ('Shell Berlin Mitte', 'Gasoline 98', 9000.000, 20000.000),
	    ('Shell Berlin Mitte', 'LPG', 6000.000, 15000.000),
	    ('Benzina Prague', 'Diesel', 13000.000, 28000.000),
	    ('Benzina Prague', 'Gasoline 95', 10000.000, 25000.000),
	    ('Benzina Prague', 'Ethanol 85', 3000.000, 10000.000),
	    ('Circle K Vilnius', 'Diesel', 12000.000, 25000.000),
	    ('Circle K Vilnius', 'Gasoline 95', 9000.000, 22000.000)
) stf(station_name, fuel_name, current_quantity, tank_capacity)
INNER JOIN fuel_retail.fuel_station fs ON LOWER(fs.station_name) = LOWER(stf.station_name)
INNER JOIN fuel_retail.fuel_type ft ON LOWER(ft.fuel_name) = LOWER(stf.fuel_name)
ON CONFLICT (fuel_station_id, fuel_type_id) DO NOTHING
RETURNING *;

COMMIT;


BEGIN;

INSERT INTO fuel_retail.replenishment (supplier_id, station_fuel_id, quantity_received, delivery_datetime)
SELECT 
	s.supplier_id,
	sf.station_fuel_id,
	rls.quantity_received,
	rls.delivery_datetime::TIMESTAMP
FROM (
	VALUES
	    ('PKN Orlen', 'Orlen Warsaw Central', 'Diesel', 8000.000, '2026-02-05 07:30:00'),
	    ('PKN Orlen', 'Orlen Warsaw Central', 'Gasoline 95', 6500.000, '2026-02-10 06:45:00'),
	    ('Lotos Group', 'Lotos Krakow Old Town', 'Diesel', 7500.000, '2026-02-12 08:00:00'),
	    ('Lotos Group', 'Lotos Krakow Old Town', 'Gasoline 95', 5000.000, '2026-02-20 07:15:00'),
	    ('PKN Orlen', 'Orlen Gdansk Marina', 'Diesel', 9000.000, '2026-03-02 06:30:00'),
	    ('Shell Deutschland', 'Shell Berlin Mitte', 'Diesel', 10000.000, '2026-03-08 05:45:00'),
	    ('Shell Deutschland', 'Shell Berlin Mitte', 'Gasoline 95', 8000.000, '2026-03-15 06:00:00'),
	    ('MOL Group', 'Benzina Prague', 'Diesel', 7000.000, '2026-03-22 07:00:00'),
	    ('BP Europa', 'Circle K Vilnius', 'Diesel', 6500.000, '2026-04-05 08:30:00'),
	    ('TotalEnergies', 'Orlen Warsaw Central', 'LPG', 3500.000, '2026-04-12 09:00:00'),
	    ('PKN Orlen', 'Orlen Warsaw Central', 'Diesel', 7500.000, '2026-04-18 06:30:00'),
	    ('Lotos Group', 'Orlen Gdansk Marina', 'AdBlue', 1500.000, '2026-04-20 10:00:00')
) rls(supplier_name, station_name, fuel_name, quantity_received, delivery_datetime)
INNER JOIN fuel_retail.supplier s ON LOWER(s.supplier_name) = LOWER(rls.supplier_name)
INNER JOIN fuel_retail.fuel_station fs ON LOWER(fs.station_name) = LOWER(rls.station_name)
INNER JOIN fuel_retail.fuel_type ft ON LOWER(ft.fuel_name) = LOWER(rls.fuel_name)
INNER JOIN fuel_retail.station_fuel sf ON sf.fuel_station_id = fs.fuel_station_id AND
		   sf.fuel_type_id = ft.fuel_type_id
WHERE NOT EXISTS (
    SELECT
    	*
    FROM fuel_retail.replenishment r
    WHERE r.supplier_id = s.supplier_id AND
    	  r.station_fuel_id = sf.station_fuel_id AND
    	  r.delivery_datetime = rls.delivery_datetime::TIMESTAMP
)
RETURNING *;

COMMIT;

BEGIN;

INSERT INTO fuel_retail.station_fuel_price (station_fuel_id, regular_price, discounted_price, effective_from)
SELECT 
	sf.station_fuel_id,
	stfp.regular_price,
	stfp.discounted_price,
	stfp.effective_from::TIMESTAMP
FROM (
	VALUES
	    ('Orlen Warsaw Central', 'Diesel', 6.59, 6.39, '2026-01-23 00:00:00'),
	    ('Orlen Warsaw Central', 'Gasoline 95', 6.29, 6.09, '2026-01-23 00:00:00'),
	    ('Orlen Warsaw Central', 'Gasoline 98', 6.89, NULL, '2026-01-23 00:00:00'),
	    ('Orlen Warsaw Central', 'LPG', 3.19, NULL, '2026-01-23 00:00:00'),
	    ('Lotos Krakow Old Town', 'Diesel', 6.55, 6.35, '2026-01-23 00:00:00'),
	    ('Lotos Krakow Old Town', 'Gasoline 95', 6.25, NULL, '2026-01-23 00:00:00'),
	    ('Lotos Krakow Old Town', 'Gasoline 98', 6.85, NULL, '2026-01-23 00:00:00'),
	    ('Orlen Gdansk Marina', 'Diesel', 6.60, NULL, '2026-01-23 00:00:00'),
	    ('Orlen Gdansk Marina', 'Gasoline 95', 6.30, NULL, '2026-01-23 00:00:00'),
	    ('Orlen Gdansk Marina', 'AdBlue', 1.99, NULL, '2026-01-23 00:00:00'),
	    ('Shell Berlin Mitte', 'Diesel', 1.75, 1.69, '2026-01-23 00:00:00'),
	    ('Shell Berlin Mitte', 'Gasoline 95', 1.82, NULL, '2026-01-23 00:00:00'),
	    ('Shell Berlin Mitte', 'Gasoline 98', 1.92, NULL, '2026-01-23 00:00:00'),
	    ('Shell Berlin Mitte', 'LPG', 0.95, NULL, '2026-01-23 00:00:00'),
	    ('Benzina Prague', 'Diesel', 38.90, NULL, '2026-01-23 00:00:00'),
	    ('Benzina Prague', 'Gasoline 95', 36.50, NULL, '2026-01-23 00:00:00'),
	    ('Benzina Prague', 'Ethanol 85', 25.90, NULL, '2026-01-23 00:00:00'),
	    ('Circle K Vilnius', 'Diesel', 1.62, NULL, '2026-01-23 00:00:00'),
	    ('Circle K Vilnius', 'Gasoline 95', 1.58, NULL, '2026-01-23 00:00:00')
) stfp(station_name, fuel_name, regular_price, discounted_price, effective_from)
INNER JOIN fuel_retail.fuel_station fs ON LOWER(fs.station_name) = LOWER(stfp.station_name)
INNER JOIN fuel_retail.fuel_type ft ON LOWER(ft.fuel_name) = LOWER(stfp.fuel_name)
INNER JOIN fuel_retail.station_fuel sf ON sf.fuel_station_id = fs.fuel_station_id AND
		   sf.fuel_type_id = ft.fuel_type_id
WHERE NOT EXISTS (
    SELECT
    	*
    FROM fuel_retail.station_fuel_price sfp
    WHERE sfp.station_fuel_id = sf.station_fuel_id AND
    	  sfp.effective_from = stfp.effective_from::TIMESTAMP
)
RETURNING *;

COMMIT;

BEGIN;

INSERT INTO fuel_retail.sale (payment_method_id, fuel_station_id, station_fuel_id, customer_id, staff_id, quantity_sold, unit_price, was_discounted, sale_datetime)
SELECT
	pm.payment_method_id,
	fs.fuel_station_id,
	sf.station_fuel_id,
	c.customer_id,
	st.staff_id,
	sle.quantity_sold,
	sle.unit_price,
	sle.was_discounted,
	sle.sale_datetime::TIMESTAMP
FROM (
	VALUES
	    ('Cash', 'Orlen Warsaw Central', 'Diesel', NULL::VARCHAR, 'tomasz.lewandowski@orlen.pl', 45.500, 6.59, FALSE, '2026-02-02 09:15:00'),
	    ('Credit Card', 'Orlen Warsaw Central', 'Gasoline 95', NULL::VARCHAR, 'katarzyna.wojcik@orlen.pl', 38.200, 6.09, TRUE, '2026-02-05 14:30:00'),
	    ('Fleet Card', 'Lotos Krakow Old Town', 'Diesel', 'PL5213654897', 'piotr.kowalczyk@lotos.pl', 120.000, 6.35, TRUE, '2026-02-08 11:20:00'),
	    ('Debit Card', 'Orlen Gdansk Marina', 'Diesel', 'PL5832456789', 'magdalena.nowak@orlen.pl', 52.000, 6.60, FALSE, '2026-02-12 16:45:00'),
	    ('Mobile App', 'Shell Berlin Mitte', 'Gasoline 95', NULL::VARCHAR, 'klaus.schmidt@shell.de', 40.000, 1.82, FALSE, '2026-02-15 10:00:00'),
	    ('Cash', 'Benzina Prague', 'Gasoline 95', NULL::VARCHAR, 'petr.svoboda@benzina.cz', 35.000, 36.50, FALSE, '2026-02-18 12:30:00'),
	    ('Credit Card', 'Circle K Vilnius', 'Diesel', 'LT123456789', 'jonas.petrauskas@circlek.lt', 60.000, 1.62, FALSE, '2026-02-22 17:15:00'),
	    ('Cash', 'Orlen Warsaw Central', 'Diesel', NULL::VARCHAR, 'tomasz.lewandowski@orlen.pl', 42.000, 6.59, FALSE, '2026-03-05 08:45:00'),
	    ('Mobile App', 'Orlen Warsaw Central', 'Gasoline 95', NULL::VARCHAR, 'katarzyna.wojcik@orlen.pl', 35.000, 6.09, TRUE, '2026-03-10 13:20:00'),
	    ('Fleet Card', 'Lotos Krakow Old Town', 'Diesel', 'PL5213654897', 'piotr.kowalczyk@lotos.pl', 150.000, 6.35, TRUE, '2026-03-18 09:00:00'),
	    ('Debit Card', 'Shell Berlin Mitte', 'Diesel', 'DE812345678', 'anna.weber@shell.de', 48.000, 1.69, TRUE, '2026-03-20 15:30:00'),
	    ('Cash', 'Shell Berlin Mitte', 'LPG', NULL::VARCHAR, 'klaus.schmidt@shell.de', 30.000, 0.95, FALSE, '2026-03-25 11:45:00'),
	    ('Fuel Voucher', 'Benzina Prague', 'Ethanol 85', 'CZ12345678', 'petr.svoboda@benzina.cz', 55.000, 25.90, FALSE, '2026-03-28 14:00:00'),
	    ('Cash', 'Orlen Gdansk Marina', 'Gasoline 95', NULL::VARCHAR, 'magdalena.nowak@orlen.pl', 40.000, 6.30, FALSE, '2026-04-02 10:15:00'),
	    ('Credit Card', 'Orlen Warsaw Central', 'LPG', 'PL5862381248', 'tomasz.lewandowski@orlen.pl', 45.000, 3.19, FALSE, '2026-04-08 16:00:00'),
	    ('Mobile App', 'Circle K Vilnius', 'Gasoline 95', NULL::VARCHAR, 'jonas.petrauskas@circlek.lt', 38.000, 1.58, FALSE, '2026-04-12 12:30:00'),
	    ('Fleet Card', 'Shell Berlin Mitte', 'Diesel', 'PL5213654897', 'anna.weber@shell.de', 180.000, 1.75, FALSE, '2026-04-15 07:45:00'),
	    ('Debit Card', 'Benzina Prague', 'Diesel', 'CZ12345678', 'petr.svoboda@benzina.cz', 50.000, 38.90, FALSE, '2026-04-18 13:20:00'),
	    ('Cash', 'Orlen Gdansk Marina', 'AdBlue', NULL::VARCHAR, 'magdalena.nowak@orlen.pl', 10.000, 1.99, FALSE, '2026-04-20 09:30:00'),
	    ('Credit Card', 'Lotos Krakow Old Town', 'Gasoline 98', 'PL6771234567', 'piotr.kowalczyk@lotos.pl', 35.000, 6.85, FALSE, '2026-04-22 15:00:00')
) sle(method_name, station_name, fuel_name, tin_number, staff_email, quantity_sold, unit_price, was_discounted, sale_datetime)
INNER JOIN fuel_retail.payment_method pm ON LOWER(pm.method_name) = LOWER(sle.method_name)
INNER JOIN fuel_retail.fuel_station fs ON LOWER(fs.station_name) = LOWER(sle.station_name)
INNER JOIN fuel_retail.fuel_type ft ON LOWER(ft.fuel_name) = LOWER(sle.fuel_name)
INNER JOIN fuel_retail.station_fuel sf ON sf.fuel_station_id = fs.fuel_station_id AND
		   sf.fuel_type_id = ft.fuel_type_id
LEFT JOIN fuel_retail.customer c ON c.tin_number = sle.tin_number
INNER JOIN fuel_retail.staff st ON LOWER(st.staff_email) = LOWER(sle.staff_email)
WHERE NOT EXISTS (
    SELECT
    	*
    FROM fuel_retail.sale s
    WHERE s.station_fuel_id = sf.station_fuel_id AND
    	  s.staff_id = st.staff_id AND
    	  s.sale_datetime = sle.sale_datetime::TIMESTAMP
)
RETURNING *;

COMMIT;


/*
update_customer_field: generic single-column updater for the customer table

design notes:
- whitelist of allowed columns: only customer_name, tin_number and customer_email can be updated. PK/FK/audit columns are rejected to prevent corruption (e.g. accidentally rewriting customer_id)
- the whitelisted columns are all VARCHAR, so the TEXT parameter binds cleanly via implicit cast
- numeric/timestamp columns would need explicit casts and aren't worth the complexity here
- updated_at is touched automatically by the same UPDATE
*/

CREATE OR REPLACE FUNCTION fuel_retail.update_customer_field(p_customer_id BIGINT, p_column_name TEXT, p_new_value TEXT)
RETURNS TABLE (
    customer_id BIGINT,
    address_id BIGINT,
    customer_name VARCHAR(128),
    tin_number VARCHAR(32),
    customer_email VARCHAR(256),
    created_at TIMESTAMP,
    updated_at TIMESTAMP
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF LOWER(p_column_name) NOT IN ('customer_name', 'tin_number', 'customer_email') THEN
        RAISE EXCEPTION 'Column "%" is not updatable via this function', p_column_name;
    END IF;

    IF NOT EXISTS (
        SELECT
            *
        FROM fuel_retail.customer c
        WHERE c.customer_id = p_customer_id
    ) THEN
        RAISE EXCEPTION 'Customer with customer_id = % does not exist', p_customer_id;
    END IF;

    RETURN QUERY EXECUTE
        'UPDATE fuel_retail.customer
        SET ' || quote_ident(LOWER(p_column_name)) || ' = $1, updated_at = CURRENT_TIMESTAMP
        WHERE customer_id = $2
        RETURNING *'
    USING p_new_value, p_customer_id;
END;
$$;


/*
add_sale: records a new sale and decrements the tank in one transaction
design notes:

- validates every business rule up front and raises a clear error message
- the "deduct stock" step is a conditional UPDATE (`current_quantity >= p_quantity_sold`) that returns nothing when there isn't enough fuel
- the sale row is inserted only after the deduction succeeds, so any failure leaves both tables consistent
- RETURNS VOID: callers do not need the new id
- RAISE NOTICE at the end gives a human-readable confirmation
*/

CREATE OR REPLACE FUNCTION fuel_retail.add_sale(
    p_method_name TEXT,
    p_station_name TEXT,
    p_fuel_name TEXT,
    p_staff_email TEXT,
    p_quantity_sold NUMERIC,
    p_unit_price NUMERIC,
    p_customer_tin TEXT DEFAULT NULL,
    p_was_discounted BOOLEAN DEFAULT FALSE,
    p_sale_datetime TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_payment_method_id BIGINT;
    v_station_fuel_id BIGINT;
    v_fuel_station_id BIGINT;
    v_remaining NUMERIC;
    v_current_quantity NUMERIC;
    v_staff_id BIGINT;
    v_staff_station_id BIGINT;
    v_customer_id BIGINT;
    v_new_sale_id BIGINT;
BEGIN
    SELECT
        payment_method_id
    INTO v_payment_method_id
    FROM fuel_retail.payment_method
    WHERE LOWER(method_name) = LOWER(p_method_name);

    IF v_payment_method_id IS NULL THEN
        RAISE EXCEPTION 'Payment method "%" does not exist', p_method_name;
    END IF;

    SELECT
        sf.station_fuel_id,
        sf.fuel_station_id
    INTO v_station_fuel_id, v_fuel_station_id
    FROM fuel_retail.station_fuel sf
    INNER JOIN fuel_retail.fuel_station fs ON fs.fuel_station_id = sf.fuel_station_id
    INNER JOIN fuel_retail.fuel_type ft ON ft.fuel_type_id = sf.fuel_type_id
    WHERE LOWER(fs.station_name) = LOWER(p_station_name) AND
          LOWER(ft.fuel_name) = LOWER(p_fuel_name);

    IF v_station_fuel_id IS NULL THEN
        RAISE EXCEPTION 'Station "%" does not sell fuel "%"', p_station_name, p_fuel_name;
    END IF;

    SELECT
        staff_id,
        fuel_station_id
    INTO v_staff_id, v_staff_station_id
    FROM fuel_retail.staff
    WHERE LOWER(staff_email) = LOWER(p_staff_email);

    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Staff with email "%" does not exist', p_staff_email;
    END IF;

    IF v_staff_station_id <> v_fuel_station_id THEN
        RAISE EXCEPTION 'Staff "%" does not work at station "%"', p_staff_email, p_station_name;
    END IF;

    IF p_customer_tin IS NOT NULL THEN
        SELECT
            customer_id
        INTO v_customer_id
        FROM fuel_retail.customer
        WHERE LOWER(tin_number) = LOWER(p_customer_tin);

        IF v_customer_id IS NULL THEN
            RAISE EXCEPTION 'Customer with TIN "%" does not exist', p_customer_tin;
        END IF;
    END IF;

    UPDATE fuel_retail.station_fuel
    SET current_quantity = current_quantity - p_quantity_sold
    WHERE station_fuel_id = v_station_fuel_id AND
          current_quantity >= p_quantity_sold
    RETURNING current_quantity INTO v_remaining;

    IF NOT FOUND THEN
        SELECT
            current_quantity
        INTO v_current_quantity
        FROM fuel_retail.station_fuel
        WHERE station_fuel_id = v_station_fuel_id;

        RAISE EXCEPTION 'Insufficient fuel at "%" for "%": tank has %, sale needs %', p_station_name, p_fuel_name, v_current_quantity, p_quantity_sold;
    END IF;

    INSERT INTO fuel_retail.sale (
        payment_method_id,
        fuel_station_id,
        station_fuel_id,
        customer_id,
        staff_id,
        quantity_sold,
        unit_price,
        was_discounted,
        sale_datetime
    )
    VALUES (
        v_payment_method_id,
        v_fuel_station_id,
        v_station_fuel_id,
        v_customer_id,
        v_staff_id,
        p_quantity_sold,
        p_unit_price,
        p_was_discounted,
        p_sale_datetime
    )
    RETURNING sale_id INTO v_new_sale_id;

    RAISE NOTICE 'Sale % added: station="%", fuel="%", staff="%", quantity=%, unit_price=%, customer_tin=%, tank_after=%',
        v_new_sale_id, p_station_name, p_fuel_name, p_staff_email, p_quantity_sold, p_unit_price, COALESCE(p_customer_tin, 'walk-in'), v_remaining;
END;
$$;


/*
v_latest_quarter_sales_analytics: per-station/per-fuel KPIs for the most recent calendar quarter present in the sale table

design notes:
- the CTE picks the quarter from MAX(sale_datetime) so the view always reports on whatever the "current" quarter happens to be in the data
- FILTER (WHERE ...) is used to split B2B (customer_id IS NOT NULL) from walk-in revenue without having to join twice
*/

CREATE OR REPLACE VIEW fuel_retail.v_latest_quarter_sales_analytics AS
WITH latest_quarter AS (
    SELECT 
        DATE_TRUNC('quarter', MAX(sale_datetime)) AS quarter_start
    FROM fuel_retail.sale
)
SELECT
    EXTRACT(YEAR FROM lq.quarter_start)::INT AS sales_year,
    EXTRACT(QUARTER FROM lq.quarter_start)::INT AS sales_quarter,
    cn.country_name,
    ct.city_name,
    fs.station_name,
    cu.currency_code,
    ft.fuel_name,
    COUNT(*) AS sales_count,
    COUNT(*) FILTER (WHERE s.customer_id IS NOT NULL) AS b2b_sales_count,
    COUNT(*) FILTER (WHERE s.customer_id IS NULL) AS walk_in_sales_count,
    SUM(s.quantity_sold) AS total_quantity_sold,
    SUM(s.total_price) AS total_revenue,
    SUM(s.total_price) FILTER (WHERE s.customer_id IS NOT NULL) AS b2b_revenue,
    SUM(s.total_price) FILTER (WHERE s.customer_id IS NULL) AS walk_in_revenue,
    ROUND(AVG(s.unit_price), 2) AS avg_unit_price,
    MIN(s.unit_price) AS min_unit_price,
    MAX(s.unit_price) AS max_unit_price,
    COUNT(*) FILTER (WHERE s.was_discounted) AS discounted_sales_count,
    COUNT(DISTINCT s.customer_id) AS distinct_b2b_customers,
    COUNT(DISTINCT s.staff_id) AS distinct_staff
FROM fuel_retail.sale s
CROSS JOIN latest_quarter lq
INNER JOIN fuel_retail.station_fuel sf ON sf.station_fuel_id = s.station_fuel_id
INNER JOIN fuel_retail.fuel_station fs ON fs.fuel_station_id = sf.fuel_station_id
INNER JOIN fuel_retail.fuel_type ft ON ft.fuel_type_id = sf.fuel_type_id
INNER JOIN fuel_retail.address a ON a.address_id = fs.address_id
INNER JOIN fuel_retail.city ct ON ct.city_id = a.city_id
INNER JOIN fuel_retail.country cn ON cn.country_id = ct.country_id
INNER JOIN fuel_retail.currency cu ON cu.currency_id = fs.currency_id
WHERE s.sale_datetime >= lq.quarter_start AND
      s.sale_datetime < lq.quarter_start + INTERVAL '3 months'
GROUP BY lq.quarter_start, cn.country_name, ct.city_name, fs.station_name, cu.currency_code, ft.fuel_name
ORDER BY total_revenue DESC;


-- create manager role

-- 1. group role: holds the read privileges, no one logs in as this role
DO LANGUAGE plpgsql $$
BEGIN
    IF NOT EXISTS (SELECT * FROM pg_roles WHERE rolname = 'fuel_retail_readonly') THEN
        CREATE ROLE fuel_retail_readonly NOLOGIN;
    END IF;
END
$$;

GRANT CONNECT ON DATABASE fuel_station_network TO fuel_retail_readonly;
GRANT USAGE ON SCHEMA fuel_retail TO fuel_retail_readonly;

GRANT SELECT ON ALL TABLES IN SCHEMA fuel_retail TO fuel_retail_readonly;

ALTER DEFAULT PRIVILEGES IN SCHEMA fuel_retail -- apply SELECT to anything created in the schema later so we don't have to remember to re-grant
    GRANT SELECT ON TABLES TO fuel_retail_readonly;


-- 2. login role for the specific staff member (staff_id = 6)
DO LANGUAGE plpgsql $$
BEGIN
    IF NOT EXISTS (SELECT * FROM pg_roles WHERE rolname = 'manager_staff_6') THEN
        CREATE ROLE manager_staff_6
            LOGIN
            PASSWORD 'managerpassword'
            CONNECTION LIMIT 5; -- CONNECTION LIMIT 5 caps how many concurrent sessions this single person can open
    END IF;
END
$$;

GRANT fuel_retail_readonly TO manager_staff_6;