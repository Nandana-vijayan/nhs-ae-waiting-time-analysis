/* =============================================================================
   03_waiting_time_analysis.sql
   -----------------------------------------------------------------------------
   BUSINESS QUESTIONS
     Q1  How does England perform against the 4-hour standard and the
         operational targets, for all A&E types and for Type 1 (major EDs) alone?
     Q2  Which regions perform best and worst, and what share of national
         activity and breaches does each one carry?
     Q3  How many additional patients would each region need to treat within
         4 hours to reach each target?
   TECHNIQUES  CROSS JOIN to a parameter table, window aggregates (SUM/AVG OVER),
               RANK(), CEIL-style arithmetic, MAX() scalar, reusable view.
============================================================================= */

DROP VIEW IF EXISTS vw_region_summary;

-- Q1. National headline vs every target (one row per target)
WITH national AS (
    SELECT SUM(att_all)      AS att_all,
           SUM(within4h_all) AS within_all,
           SUM(att_t1)       AS att_t1,
           SUM(within4h_t1)  AS within_t1
    FROM vw_provider_metrics
)
SELECT
    t.target_code,
    t.pct_within_4h                                                    AS target_pct,
    ROUND(100.0 * n.within_all / n.att_all, 2)                         AS actual_pct_all_types,
    ROUND(100.0 * n.within_all / n.att_all - t.pct_within_4h, 2)       AS gap_pp_all_types,
    ROUND(100.0 * n.within_t1 / n.att_t1, 2)                           AS actual_pct_type1,
    ROUND(100.0 * n.within_t1 / n.att_t1 - t.pct_within_4h, 2)         AS gap_pp_type1,
    -- extra patients needed within 4h (all types) to hit the target
    MAX(0, CAST(ROUND(t.pct_within_4h / 100.0 * n.att_all - n.within_all + 0.4999) AS INTEGER))
                                                                       AS extra_patients_needed_all_types
FROM national AS n
CROSS JOIN ref_target AS t
ORDER BY t.pct_within_4h DESC;

/* -----------------------------------------------------------------------------
   Q2 + Q3. Regional summary view (exported for dashboards)
----------------------------------------------------------------------------- */
CREATE VIEW vw_region_summary AS
WITH region AS (
    SELECT region,
           COUNT(CASE WHEN att_t1 > 0 THEN 1 END)                 AS type1_eds,
           SUM(att_all)                                           AS att_all,
           SUM(over4h_all)                                        AS over4h_all,
           SUM(within4h_all)                                      AS within4h_all,
           SUM(att_t1)                                            AS att_t1,
           SUM(over4h_t1)                                         AS over4h_t1,
           SUM(dta_wait_12h_plus)                                 AS waits_12h_plus,
           SUM(emerg_adm_via_ae)                                  AS emerg_adm_via_ae
    FROM vw_provider_metrics
    GROUP BY region
),
target AS (
    SELECT pct_within_4h FROM ref_target WHERE target_code = 'OPERATIONAL_2026_27'
)
SELECT
    r.region,
    r.type1_eds,
    r.att_all,
    ROUND(100.0 * r.att_all   / SUM(r.att_all)   OVER (), 1)          AS pct_of_national_attendances,
    ROUND(100.0 * r.over4h_all / SUM(r.over4h_all) OVER (), 1)        AS pct_of_national_breaches,
    ROUND(100.0 * r.within4h_all / r.att_all, 2)                      AS pct_within4h_all,
    ROUND(100.0 * (r.att_t1 - r.over4h_t1) / r.att_t1, 2)             AS pct_within4h_t1,
    -- distance from the national figure, in percentage points
    ROUND(100.0 * r.within4h_all / r.att_all
          - 100.0 * SUM(r.within4h_all) OVER () / SUM(r.att_all) OVER (), 2) AS diff_vs_england_pp,
    RANK() OVER (ORDER BY 1.0 * r.within4h_all / r.att_all DESC)      AS rank_all_types,
    RANK() OVER (ORDER BY 1.0 * r.over4h_t1 / r.att_t1 ASC)           AS rank_type1,
    r.waits_12h_plus,
    ROUND(100.0 * r.waits_12h_plus / r.emerg_adm_via_ae, 2)           AS pct_adm_waiting_12h_plus,
    MAX(0, CAST(ROUND(t.pct_within_4h / 100.0 * r.att_all - r.within4h_all + 0.4999) AS INTEGER))
                                                                      AS extra_patients_to_hit_82pct
FROM region AS r
CROSS JOIN target AS t;

SELECT * FROM vw_region_summary ORDER BY rank_all_types;

-- Spread between best and worst region (Type 1): a one-line answer for stakeholders
SELECT
    MAX(CASE WHEN rank_type1 = 1 THEN region END)                        AS best_region_type1,
    MAX(pct_within4h_t1)                                                 AS best_pct,
    MAX(CASE WHEN rank_type1 = (SELECT MAX(rank_type1) FROM vw_region_summary) THEN region END) AS worst_region_type1,
    MIN(pct_within4h_t1)                                                 AS worst_pct,
    ROUND(MAX(pct_within4h_t1) - MIN(pct_within4h_t1), 2)                AS spread_pp
FROM vw_region_summary;
