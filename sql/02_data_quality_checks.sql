/* =============================================================================
   02_data_quality_checks.sql
   -----------------------------------------------------------------------------
   PURPOSE  Automated data-quality scorecard. Every check returns PASS / FAIL /
            WARN, so the whole dataset can be signed off in one query.
            Reconciles our provider-level sums against NHS England's published
            national TOTAL row, measure by measure.
   TECHNIQUES  View-based test suite, UNION ALL, ROW_NUMBER() duplicate
               detection, GLOB pattern validation, unpivot + join reconciliation.
============================================================================= */

DROP VIEW IF EXISTS vw_measure_reconciliation;
DROP VIEW IF EXISTS vw_data_quality_checks;

/* -----------------------------------------------------------------------------
   2.1 Reconciliation: sum of providers vs the published TOTAL row
       The wide tables are unpivoted (one row per measure) so they can be joined.
----------------------------------------------------------------------------- */
CREATE VIEW vw_measure_reconciliation AS
WITH calc AS (
    SELECT 'att_t1' AS measure, SUM(att_t1) AS calculated FROM fact_ae_monthly UNION ALL
    SELECT 'att_t2',            SUM(att_t2)              FROM fact_ae_monthly UNION ALL
    SELECT 'att_other',         SUM(att_other)           FROM fact_ae_monthly UNION ALL
    SELECT 'att_booked_t1',     SUM(att_booked_t1)       FROM fact_ae_monthly UNION ALL
    SELECT 'att_booked_t2',     SUM(att_booked_t2)       FROM fact_ae_monthly UNION ALL
    SELECT 'att_booked_other',  SUM(att_booked_other)    FROM fact_ae_monthly UNION ALL
    SELECT 'over4h_t1',         SUM(over4h_t1)           FROM fact_ae_monthly UNION ALL
    SELECT 'over4h_t2',         SUM(over4h_t2)           FROM fact_ae_monthly UNION ALL
    SELECT 'over4h_other',      SUM(over4h_other)        FROM fact_ae_monthly UNION ALL
    SELECT 'over4h_booked_t1',  SUM(over4h_booked_t1)    FROM fact_ae_monthly UNION ALL
    SELECT 'over4h_booked_t2',  SUM(over4h_booked_t2)    FROM fact_ae_monthly UNION ALL
    SELECT 'over4h_booked_other', SUM(over4h_booked_other) FROM fact_ae_monthly UNION ALL
    SELECT 'dta_wait_4_12h',    SUM(dta_wait_4_12h)      FROM fact_ae_monthly UNION ALL
    SELECT 'dta_wait_12h_plus', SUM(dta_wait_12h_plus)   FROM fact_ae_monthly UNION ALL
    SELECT 'emerg_adm_t1',      SUM(emerg_adm_t1)        FROM fact_ae_monthly UNION ALL
    SELECT 'emerg_adm_t2',      SUM(emerg_adm_t2)        FROM fact_ae_monthly UNION ALL
    SELECT 'emerg_adm_other',   SUM(emerg_adm_other)     FROM fact_ae_monthly UNION ALL
    SELECT 'emerg_adm_non_ae',  SUM(emerg_adm_non_ae)    FROM fact_ae_monthly
),
published AS (
    SELECT 'att_t1' AS measure, att_t1 AS published FROM ref_published_total UNION ALL
    SELECT 'att_t2',            att_t2              FROM ref_published_total UNION ALL
    SELECT 'att_other',         att_other           FROM ref_published_total UNION ALL
    SELECT 'att_booked_t1',     att_booked_t1       FROM ref_published_total UNION ALL
    SELECT 'att_booked_t2',     att_booked_t2       FROM ref_published_total UNION ALL
    SELECT 'att_booked_other',  att_booked_other    FROM ref_published_total UNION ALL
    SELECT 'over4h_t1',         over4h_t1           FROM ref_published_total UNION ALL
    SELECT 'over4h_t2',         over4h_t2           FROM ref_published_total UNION ALL
    SELECT 'over4h_other',      over4h_other        FROM ref_published_total UNION ALL
    SELECT 'over4h_booked_t1',  over4h_booked_t1    FROM ref_published_total UNION ALL
    SELECT 'over4h_booked_t2',  over4h_booked_t2    FROM ref_published_total UNION ALL
    SELECT 'over4h_booked_other', over4h_booked_other FROM ref_published_total UNION ALL
    SELECT 'dta_wait_4_12h',    dta_wait_4_12h      FROM ref_published_total UNION ALL
    SELECT 'dta_wait_12h_plus', dta_wait_12h_plus   FROM ref_published_total UNION ALL
    SELECT 'emerg_adm_t1',      emerg_adm_t1        FROM ref_published_total UNION ALL
    SELECT 'emerg_adm_t2',      emerg_adm_t2        FROM ref_published_total UNION ALL
    SELECT 'emerg_adm_other',   emerg_adm_other     FROM ref_published_total UNION ALL
    SELECT 'emerg_adm_non_ae',  emerg_adm_non_ae    FROM ref_published_total
)
SELECT c.measure,
       c.calculated,
       p.published,
       c.calculated - p.published                       AS difference,
       CASE WHEN c.calculated = p.published THEN 'MATCH' ELSE 'MISMATCH' END AS status
FROM calc AS c
LEFT JOIN published AS p ON p.measure = c.measure;

/* -----------------------------------------------------------------------------
   2.2 The data-quality scorecard
----------------------------------------------------------------------------- */
CREATE VIEW vw_data_quality_checks AS
WITH
raw_body AS (               -- raw rows excluding the national TOTAL
    SELECT * FROM stg_ae_raw WHERE TRIM("Parent Org") <> 'TOTAL'
),
dupes AS (                  -- ROW_NUMBER flags every copy after the first
    SELECT TRIM("Org Code") AS org_code,
           ROW_NUMBER() OVER (PARTITION BY TRIM("Org Code") ORDER BY "Org name") AS rn
    FROM raw_body
),
checks (check_id, check_area, check_name, failed_rows, severity) AS (
    SELECT 1, 'Completeness', 'Raw rows loaded to fact table (raw - fact)',
           (SELECT COUNT(*) FROM raw_body) - (SELECT COUNT(*) FROM fact_ae_monthly), 'FAIL'
    UNION ALL
    SELECT 2, 'Completeness', 'Missing or blank organisation codes',
           (SELECT COUNT(*) FROM raw_body WHERE "Org Code" IS NULL OR TRIM("Org Code") = ''), 'FAIL'
    UNION ALL
    SELECT 3, 'Completeness', 'Missing or blank organisation names',
           (SELECT COUNT(*) FROM raw_body WHERE "Org name" IS NULL OR TRIM("Org name") = ''), 'FAIL'
    UNION ALL
    SELECT 4, 'Uniqueness', 'Duplicate organisation codes',
           (SELECT COUNT(*) FROM dupes WHERE rn > 1), 'FAIL'
    UNION ALL
    SELECT 5, 'Validity', 'Non-numeric values in Type 1 attendance / breach columns',
           (SELECT COUNT(*) FROM raw_body
             WHERE "A&E attendances Type 1"       GLOB '*[^0-9]*'
                OR "Attendances over 4hrs Type 1" GLOB '*[^0-9]*'), 'FAIL'
    UNION ALL
    SELECT 6, 'Validity', 'Region names with leading/trailing whitespace (cleaned in model)',
           (SELECT COUNT(*) FROM raw_body WHERE "Parent Org" <> TRIM("Parent Org")), 'WARN'
    UNION ALL
    SELECT 7, 'Validity', 'Period values not matching MSitAE-<MONTH>-<YYYY>',
           (SELECT COUNT(*) FROM raw_body WHERE Period NOT GLOB 'MSitAE-[A-Z]*-[0-9][0-9][0-9][0-9]'), 'FAIL'
    UNION ALL
    SELECT 8, 'Consistency', '4h breaches greater than attendances (any department type)',
           (SELECT COUNT(*) FROM fact_ae_monthly
             WHERE over4h_t1 > att_t1 OR over4h_t2 > att_t2 OR over4h_other > att_other
                OR over4h_booked_t1 > att_booked_t1 OR over4h_booked_t2 > att_booked_t2
                OR over4h_booked_other > att_booked_other), 'FAIL'
    UNION ALL
    SELECT 9, 'Consistency', 'Type 1 emergency admissions greater than Type 1 attendances',
           (SELECT COUNT(*) FROM fact_ae_monthly WHERE emerg_adm_t1 > att_t1 + att_booked_t1), 'FAIL'
    UNION ALL
    SELECT 10, 'Consistency', 'Orphan fact rows (no matching provider)',
           (SELECT COUNT(*) FROM fact_ae_monthly AS f
             LEFT JOIN dim_provider AS p ON p.org_code = f.org_code
             WHERE p.org_code IS NULL), 'FAIL'
    UNION ALL
    SELECT 11, 'Reconciliation', 'Measures not matching the published national TOTAL',
           (SELECT COUNT(*) FROM vw_measure_reconciliation WHERE status <> 'MATCH'), 'FAIL'
    UNION ALL
    SELECT 12, 'Coverage', 'Organisations reporting no activity at all (kept, flagged)',
           (SELECT COUNT(*) FROM dim_provider WHERE service_model = 'No activity reported'), 'WARN'
)
SELECT check_id,
       check_area,
       check_name,
       failed_rows,
       CASE WHEN failed_rows = 0 THEN 'PASS' ELSE severity END AS result
FROM checks;

-- Run the scorecard
SELECT * FROM vw_data_quality_checks ORDER BY check_id;

-- Reconciliation detail
SELECT * FROM vw_measure_reconciliation;

-- Summary line for sign-off
SELECT SUM(result = 'PASS') AS passed,
       SUM(result = 'WARN') AS warnings,
       SUM(result = 'FAIL') AS failed,
       CASE WHEN SUM(result = 'FAIL') = 0 THEN 'DATASET APPROVED FOR ANALYSIS'
            ELSE 'INVESTIGATE BEFORE USE' END AS sign_off
FROM vw_data_quality_checks;
