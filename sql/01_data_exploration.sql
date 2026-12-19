/* =============================================================================
   01_data_exploration.sql
   -----------------------------------------------------------------------------
   PURPOSE  Understand the shape of the data before analysing it.
   TECHNIQUES  Conditional aggregation (pivot), UNION ALL unpivot, window
               totals (SUM() OVER ()), CTEs, GROUP BY with ROLLUP-style totals.
============================================================================= */

-- 1.1 Row counts at each layer of the model (raw -> clean)
SELECT 'stg_ae_raw (incl. TOTAL row)' AS layer, COUNT(*) AS row_count FROM stg_ae_raw
UNION ALL SELECT 'dim_region',      COUNT(*) FROM dim_region
UNION ALL SELECT 'dim_provider',    COUNT(*) FROM dim_provider
UNION ALL SELECT 'fact_ae_monthly', COUNT(*) FROM fact_ae_monthly;

-- 1.2 Provider mix by region: pivot service models into columns
--     (conditional aggregation: works in every SQL dialect)
SELECT
    r.region_label                                                        AS region,
    SUM(CASE WHEN p.service_model = 'Type 1 emergency department'  THEN 1 ELSE 0 END) AS type1_eds,
    SUM(CASE WHEN p.service_model = 'UTC / MIU / walk-in only'     THEN 1 ELSE 0 END) AS utc_miu_wic,
    SUM(CASE WHEN p.service_model = 'Type 2 single-specialty only' THEN 1 ELSE 0 END) AS type2_only,
    SUM(CASE WHEN p.service_model = 'No activity reported'         THEN 1 ELSE 0 END) AS no_activity,
    COUNT(*)                                                              AS total_orgs
FROM dim_provider AS p
JOIN dim_region   AS r ON r.region_id = p.region_id
GROUP BY r.region_label
UNION ALL
SELECT 'ENGLAND',
    SUM(service_model = 'Type 1 emergency department'),
    SUM(service_model = 'UTC / MIU / walk-in only'),
    SUM(service_model = 'Type 2 single-specialty only'),
    SUM(service_model = 'No activity reported'),
    COUNT(*)
FROM dim_provider;

-- 1.3 National attendance mix: unpivot the wide fact table into rows,
--     then use a window total to compute each department type's share
WITH unpivoted AS (
    SELECT 'Type 1 (major ED)'          AS dept_type, SUM(att_t1 + att_booked_t1)       AS attendances, SUM(over4h_t1 + over4h_booked_t1)       AS over_4h FROM fact_ae_monthly
    UNION ALL
    SELECT 'Type 2 (single specialty)',               SUM(att_t2 + att_booked_t2),                   SUM(over4h_t2 + over4h_booked_t2)                  FROM fact_ae_monthly
    UNION ALL
    SELECT 'Other (UTC / MIU / WIC)',                 SUM(att_other + att_booked_other),             SUM(over4h_other + over4h_booked_other)            FROM fact_ae_monthly
)
SELECT
    dept_type,
    attendances,
    ROUND(100.0 * attendances / SUM(attendances) OVER (), 1)   AS pct_of_all_attendances,
    over_4h,
    ROUND(100.0 * over_4h / SUM(over_4h) OVER (), 1)           AS pct_of_all_4h_breaches,
    ROUND(100.0 * (attendances - over_4h) / attendances, 1)    AS pct_within_4h
FROM unpivoted
ORDER BY attendances DESC;

-- 1.4 Size distribution of Type 1 EDs (monthly attendances, banded)
SELECT
    CASE
        WHEN att_t1 <  5000 THEN '1. < 5k'
        WHEN att_t1 < 10000 THEN '2. 5k - 10k'
        WHEN att_t1 < 15000 THEN '3. 10k - 15k'
        WHEN att_t1 < 20000 THEN '4. 15k - 20k'
        ELSE                     '5. 20k +'
    END                                         AS size_band,
    COUNT(*)                                    AS providers,
    SUM(att_t1)                                 AS type1_attendances,
    ROUND(100.0 * SUM(within4h_t1) / SUM(att_t1), 1) AS pct_within4h_t1
FROM vw_provider_metrics
WHERE att_t1 > 0
GROUP BY size_band
ORDER BY size_band;

-- 1.5 Five largest Type 1 EDs nationally
SELECT org_code, org_name, region, att_t1, pct_within4h_t1
FROM vw_provider_metrics
ORDER BY att_t1 DESC
LIMIT 5;
