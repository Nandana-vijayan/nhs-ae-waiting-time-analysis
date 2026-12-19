/* =============================================================================
   00_build_data_model.sql
   NHS England A&E Performance Analysis: June 2026
   -----------------------------------------------------------------------------
   PURPOSE
     Turn the raw NHS England CSV (loaded as-is into stg_ae_raw, all TEXT) into a
     clean, typed star schema with a reusable semantic view on top.

   TECHNIQUES
     ELT staging, typed DDL with CHECK / FOREIGN KEY constraints, recursive CTE
     (title-casing region names), VALUES-based lookup CTE, conditional logic for
     classification, indexes and a reusable metrics view.

   LINEAGE
     stg_ae_raw  ->  dim_region, dim_provider, fact_ae_monthly, ref_published_total
                 ->  vw_provider_metrics (one row per provider, all KPIs)

   Dialect: SQLite 3.35+ (window functions, math functions).
============================================================================= */

PRAGMA foreign_keys = ON;

-- Drop dependants first so the script is fully re-runnable
DROP VIEW  IF EXISTS vw_provider_metrics;
DROP TABLE IF EXISTS fact_ae_monthly;
DROP TABLE IF EXISTS dim_provider;
DROP TABLE IF EXISTS dim_region;
DROP TABLE IF EXISTS ref_target;
DROP TABLE IF EXISTS ref_published_total;

/* -----------------------------------------------------------------------------
   1. Reference table: performance standards
   Kept in a table (not hard-coded) so targets can change without editing queries.
   Check the latest NHS England planning guidance before quoting these figures.
----------------------------------------------------------------------------- */
CREATE TABLE ref_target (
    target_code     TEXT PRIMARY KEY,
    description     TEXT NOT NULL,
    pct_within_4h   REAL NOT NULL CHECK (pct_within_4h BETWEEN 0 AND 100)
);

INSERT INTO ref_target (target_code, description, pct_within_4h) VALUES
    ('CONSTITUTIONAL', 'NHS Constitution standard: 95% admitted, transferred or discharged within 4 hours', 95.0),
    ('OPERATIONAL_2026_27', 'Operational planning target for March 2027', 82.0),
    ('OPERATIONAL_2025_26', 'Operational planning target for March 2026', 78.0);

/* -----------------------------------------------------------------------------
   2. dim_region: cleaned region names
   Raw values carry a trailing space and are upper case, e.g. 'NHS ENGLAND SOUTH EAST '.
   A recursive CTE walks each string character by character to build a title-cased
   label ('South East', 'North East and Yorkshire').
----------------------------------------------------------------------------- */
CREATE TABLE dim_region (
    region_id     INTEGER PRIMARY KEY,
    region_name   TEXT NOT NULL UNIQUE,      -- cleaned official name
    region_label  TEXT NOT NULL UNIQUE       -- short, title-cased display label
);

INSERT INTO dim_region (region_name, region_label)
WITH RECURSIVE
src AS (
    SELECT DISTINCT
           TRIM("Parent Org")                              AS region_name,
           REPLACE(TRIM("Parent Org"), 'NHS ENGLAND ', '') AS s
    FROM stg_ae_raw
    WHERE TRIM("Parent Org") <> 'TOTAL'
),
title_case (region_name, s, i, out) AS (
    SELECT region_name, s, 1, ''
    FROM src
    UNION ALL
    SELECT region_name, s, i + 1,
           out || CASE WHEN i = 1 OR SUBSTR(s, i - 1, 1) = ' '
                       THEN UPPER(SUBSTR(s, i, 1))
                       ELSE LOWER(SUBSTR(s, i, 1)) END
    FROM title_case
    WHERE i <= LENGTH(s)
)
SELECT region_name,
       REPLACE(REPLACE(out, ' And ', ' and '), ' Of ', ' of ') AS region_label
FROM title_case
WHERE i = LENGTH(s) + 1
ORDER BY region_label;

/* -----------------------------------------------------------------------------
   3. dim_provider: one row per organisation
   org_category    : derived from the ODS code pattern
   service_model   : derived from which A&E department types report activity
----------------------------------------------------------------------------- */
CREATE TABLE dim_provider (
    org_code       TEXT PRIMARY KEY,
    org_name       TEXT NOT NULL,
    region_id      INTEGER NOT NULL REFERENCES dim_region (region_id),
    org_category   TEXT NOT NULL,
    service_model  TEXT NOT NULL
);

INSERT INTO dim_provider (org_code, org_name, region_id, org_category, service_model)
SELECT
    TRIM(s."Org Code"),
    TRIM(s."Org name"),
    r.region_id,
    CASE
        WHEN LENGTH(TRIM(s."Org Code")) = 3 AND TRIM(s."Org Code") LIKE 'R%' THEN 'NHS trust'
        WHEN LENGTH(TRIM(s."Org Code")) = 6                                  THEN 'GP practice'
        ELSE 'Independent / community provider'
    END,
    CASE
        WHEN CAST(s."A&E attendances Type 1" AS INTEGER) > 0               THEN 'Type 1 emergency department'
        WHEN CAST(s."A&E attendances Type 2" AS INTEGER) > 0               THEN 'Type 2 single-specialty only'
        WHEN CAST(s."A&E attendances Other A&E Department" AS INTEGER) > 0 THEN 'UTC / MIU / walk-in only'
        ELSE 'No activity reported'
    END
FROM stg_ae_raw AS s
JOIN dim_region AS r
  ON r.region_name = TRIM(s."Parent Org")
WHERE TRIM(s."Parent Org") <> 'TOTAL';

/* -----------------------------------------------------------------------------
   4. fact_ae_monthly: typed measures, one row per provider per month
   Period text 'MSitAE-JUNE-2026' is parsed into an ISO date with a month lookup.
   The CHECK constraints stop bad data from loading at all.
----------------------------------------------------------------------------- */
CREATE TABLE fact_ae_monthly (
    period_start        TEXT    NOT NULL,           -- ISO date, first of month
    org_code            TEXT    NOT NULL REFERENCES dim_provider (org_code),
    att_t1              INTEGER NOT NULL CHECK (att_t1 >= 0),
    att_t2              INTEGER NOT NULL CHECK (att_t2 >= 0),
    att_other           INTEGER NOT NULL CHECK (att_other >= 0),
    att_booked_t1       INTEGER NOT NULL CHECK (att_booked_t1 >= 0),
    att_booked_t2       INTEGER NOT NULL CHECK (att_booked_t2 >= 0),
    att_booked_other    INTEGER NOT NULL CHECK (att_booked_other >= 0),
    over4h_t1           INTEGER NOT NULL CHECK (over4h_t1 >= 0),
    over4h_t2           INTEGER NOT NULL CHECK (over4h_t2 >= 0),
    over4h_other        INTEGER NOT NULL CHECK (over4h_other >= 0),
    over4h_booked_t1    INTEGER NOT NULL CHECK (over4h_booked_t1 >= 0),
    over4h_booked_t2    INTEGER NOT NULL CHECK (over4h_booked_t2 >= 0),
    over4h_booked_other INTEGER NOT NULL CHECK (over4h_booked_other >= 0),
    dta_wait_4_12h      INTEGER NOT NULL CHECK (dta_wait_4_12h >= 0),
    dta_wait_12h_plus   INTEGER NOT NULL CHECK (dta_wait_12h_plus >= 0),
    emerg_adm_t1        INTEGER NOT NULL CHECK (emerg_adm_t1 >= 0),
    emerg_adm_t2        INTEGER NOT NULL CHECK (emerg_adm_t2 >= 0),
    emerg_adm_other     INTEGER NOT NULL CHECK (emerg_adm_other >= 0),
    emerg_adm_non_ae    INTEGER NOT NULL CHECK (emerg_adm_non_ae >= 0),
    PRIMARY KEY (period_start, org_code)
);

INSERT INTO fact_ae_monthly
WITH month_lookup (month_name, month_num) AS (
    VALUES ('JANUARY','01'),('FEBRUARY','02'),('MARCH','03'),('APRIL','04'),
           ('MAY','05'),('JUNE','06'),('JULY','07'),('AUGUST','08'),
           ('SEPTEMBER','09'),('OCTOBER','10'),('NOVEMBER','11'),('DECEMBER','12')
),
parsed AS (
    SELECT s.*,
           SUBSTR(s.Period, INSTR(s.Period, '-') + 1) AS month_year   -- 'JUNE-2026'
    FROM stg_ae_raw AS s
    WHERE TRIM(s."Parent Org") <> 'TOTAL'
)
SELECT
    SUBSTR(p.month_year, INSTR(p.month_year, '-') + 1) || '-' || m.month_num || '-01',
    TRIM(p."Org Code"),
    CAST(p."A&E attendances Type 1" AS INTEGER),
    CAST(p."A&E attendances Type 2" AS INTEGER),
    CAST(p."A&E attendances Other A&E Department" AS INTEGER),
    CAST(p."A&E attendances Booked Appointments Type 1" AS INTEGER),
    CAST(p."A&E attendances Booked Appointments Type 2" AS INTEGER),
    CAST(p."A&E attendances Booked Appointments Other Department" AS INTEGER),
    CAST(p."Attendances over 4hrs Type 1" AS INTEGER),
    CAST(p."Attendances over 4hrs Type 2" AS INTEGER),
    CAST(p."Attendances over 4hrs Other Department" AS INTEGER),
    CAST(p."Attendances over 4hrs Booked Appointments Type 1" AS INTEGER),
    CAST(p."Attendances over 4hrs Booked Appointments Type 2" AS INTEGER),
    CAST(p."Attendances over 4hrs Booked Appointments Other Department" AS INTEGER),
    CAST(p."Patients who have waited 4-12 hs from DTA to admission" AS INTEGER),
    CAST(p."Patients who have waited 12+ hrs from DTA to admission" AS INTEGER),
    CAST(p."Emergency admissions via A&E - Type 1" AS INTEGER),
    CAST(p."Emergency admissions via A&E - Type 2" AS INTEGER),
    CAST(p."Emergency admissions via A&E - Other A&E department" AS INTEGER),
    CAST(p."Other emergency admissions" AS INTEGER)
FROM parsed AS p
JOIN month_lookup AS m
  ON m.month_name = SUBSTR(p.month_year, 1, INSTR(p.month_year, '-') - 1);

CREATE INDEX ix_provider_region ON dim_provider (region_id);
CREATE INDEX ix_fact_org        ON fact_ae_monthly (org_code);

/* -----------------------------------------------------------------------------
   5. ref_published_total: NHS England's own national TOTAL row
   Kept apart from the fact table (so it is never double-counted) and used in
   02_data_quality_checks.sql to reconcile our sums against the published figures.
----------------------------------------------------------------------------- */
CREATE TABLE ref_published_total AS
SELECT
    CAST("A&E attendances Type 1" AS INTEGER)                                  AS att_t1,
    CAST("A&E attendances Type 2" AS INTEGER)                                  AS att_t2,
    CAST("A&E attendances Other A&E Department" AS INTEGER)                    AS att_other,
    CAST("A&E attendances Booked Appointments Type 1" AS INTEGER)              AS att_booked_t1,
    CAST("A&E attendances Booked Appointments Type 2" AS INTEGER)              AS att_booked_t2,
    CAST("A&E attendances Booked Appointments Other Department" AS INTEGER)    AS att_booked_other,
    CAST("Attendances over 4hrs Type 1" AS INTEGER)                            AS over4h_t1,
    CAST("Attendances over 4hrs Type 2" AS INTEGER)                            AS over4h_t2,
    CAST("Attendances over 4hrs Other Department" AS INTEGER)                  AS over4h_other,
    CAST("Attendances over 4hrs Booked Appointments Type 1" AS INTEGER)        AS over4h_booked_t1,
    CAST("Attendances over 4hrs Booked Appointments Type 2" AS INTEGER)        AS over4h_booked_t2,
    CAST("Attendances over 4hrs Booked Appointments Other Department" AS INTEGER) AS over4h_booked_other,
    CAST("Patients who have waited 4-12 hs from DTA to admission" AS INTEGER)  AS dta_wait_4_12h,
    CAST("Patients who have waited 12+ hrs from DTA to admission" AS INTEGER)  AS dta_wait_12h_plus,
    CAST("Emergency admissions via A&E - Type 1" AS INTEGER)                   AS emerg_adm_t1,
    CAST("Emergency admissions via A&E - Type 2" AS INTEGER)                   AS emerg_adm_t2,
    CAST("Emergency admissions via A&E - Other A&E department" AS INTEGER)     AS emerg_adm_other,
    CAST("Other emergency admissions" AS INTEGER)                              AS emerg_adm_non_ae
FROM stg_ae_raw
WHERE TRIM("Parent Org") = 'TOTAL';

/* -----------------------------------------------------------------------------
   6. vw_provider_metrics: the semantic layer
   Every later script reads from this view, so each KPI is defined in one place.
   "All types" = Type 1 + Type 2 + Other departments + booked appointments, the
   basis NHS England uses for the headline 4-hour figure.
----------------------------------------------------------------------------- */
CREATE VIEW vw_provider_metrics AS
WITH base AS (
    SELECT
        f.period_start,
        p.org_code,
        p.org_name,
        p.org_category,
        p.service_model,
        r.region_id,
        r.region_label                                                   AS region,
        f.att_t1,
        f.over4h_t1,
        f.att_t1 + f.att_t2 + f.att_other
          + f.att_booked_t1 + f.att_booked_t2 + f.att_booked_other       AS att_all,
        f.over4h_t1 + f.over4h_t2 + f.over4h_other
          + f.over4h_booked_t1 + f.over4h_booked_t2 + f.over4h_booked_other AS over4h_all,
        f.emerg_adm_t1,
        f.emerg_adm_t1 + f.emerg_adm_t2 + f.emerg_adm_other              AS emerg_adm_via_ae,
        f.dta_wait_4_12h,
        f.dta_wait_12h_plus
    FROM fact_ae_monthly AS f
    JOIN dim_provider    AS p ON p.org_code  = f.org_code
    JOIN dim_region      AS r ON r.region_id = p.region_id
)
SELECT
    base.*,
    att_t1  - over4h_t1                                            AS within4h_t1,
    att_all - over4h_all                                           AS within4h_all,
    ROUND(100.0 * (att_t1  - over4h_t1)  / NULLIF(att_t1, 0), 2)   AS pct_within4h_t1,
    ROUND(100.0 * (att_all - over4h_all) / NULLIF(att_all, 0), 2)  AS pct_within4h_all,
    ROUND(100.0 * emerg_adm_t1 / NULLIF(att_t1, 0), 2)             AS t1_admission_rate_pct,
    ROUND(100.0 * dta_wait_12h_plus / NULLIF(emerg_adm_via_ae, 0), 2) AS pct_adm_waiting_12h_plus
FROM base;
