/* =============================================================================
   06_patient_flow_admissions.sql
   -----------------------------------------------------------------------------
   BUSINESS QUESTIONS
     Q11  Where are patients waiting longest for a bed after the decision to
          admit (DTA)? "12-hour trolley waits" are a key NHS safety indicator.
     Q12  How does the admission (conversion) rate vary by region?
     Q13  Which EDs are under the most combined pressure across several KPIs?
   TECHNIQUES  Ratio metrics with NULLIF, PERCENT_RANK composite index,
               multi-metric ranking, CASE-based segmentation.
============================================================================= */

-- Q11 + Q12. Regional flow metrics
SELECT
    region,
    SUM(emerg_adm_via_ae)                                                 AS emergency_admissions_via_ae,
    ROUND(100.0 * SUM(emerg_adm_t1) / SUM(att_t1), 2)                     AS t1_admission_rate_pct,
    SUM(dta_wait_4_12h)                                                   AS dta_waits_4_12h,
    SUM(dta_wait_12h_plus)                                                AS dta_waits_12h_plus,
    ROUND(100.0 * SUM(dta_wait_12h_plus) / SUM(emerg_adm_via_ae), 2)      AS pct_admissions_waiting_12h_plus,
    ROUND(100.0 * SUM(dta_wait_12h_plus) / SUM(SUM(dta_wait_12h_plus)) OVER (), 1) AS share_of_england_12h_waits,
    RANK() OVER (ORDER BY 1.0 * SUM(dta_wait_12h_plus) / SUM(emerg_adm_via_ae) DESC) AS rank_worst_12h
FROM vw_provider_metrics
GROUP BY region
ORDER BY rank_worst_12h;

-- Q11. The 10 EDs with the highest share of admissions waiting 12h+ (min. 500 admissions)
SELECT org_name, region, emerg_adm_via_ae, dta_wait_12h_plus, pct_adm_waiting_12h_plus,
       pct_within4h_t1
FROM vw_provider_metrics
WHERE emerg_adm_via_ae >= 500
ORDER BY pct_adm_waiting_12h_plus DESC
LIMIT 10;

/* -----------------------------------------------------------------------------
   Q13. Composite pressure index
   Each KPI is turned into a 0-1 percentile with PERCENT_RANK (1 = most
   pressured), then averaged with weights. Percentile ranks put KPIs on
   different scales onto one comparable scale.
       50%  4-hour breach rate (Type 1)
       35%  % of admissions waiting 12h+ after DTA
       15%  Type 1 attendance volume (scale of demand)
----------------------------------------------------------------------------- */
WITH scored AS (
    SELECT org_name, region, att_t1, pct_within4h_t1, pct_adm_waiting_12h_plus,
           PERCENT_RANK() OVER (ORDER BY pct_within4h_t1 DESC)            AS pr_4h,
           PERCENT_RANK() OVER (ORDER BY pct_adm_waiting_12h_plus ASC)    AS pr_12h,
           PERCENT_RANK() OVER (ORDER BY att_t1 ASC)                      AS pr_volume
    FROM vw_provider_metrics
    WHERE att_t1 > 0 AND emerg_adm_via_ae > 0
),
indexed AS (
    SELECT *, ROUND(100 * (0.50 * pr_4h + 0.35 * pr_12h + 0.15 * pr_volume), 1) AS pressure_index
    FROM scored
)
SELECT RANK() OVER (ORDER BY pressure_index DESC) AS pressure_rank,
       org_name, region, att_t1, pct_within4h_t1, pct_adm_waiting_12h_plus, pressure_index,
       CASE WHEN pressure_index >= 75 THEN 'Severe'
            WHEN pressure_index >= 50 THEN 'High'
            WHEN pressure_index >= 25 THEN 'Moderate'
            ELSE 'Low' END AS pressure_band
FROM indexed
ORDER BY pressure_rank
LIMIT 15;
