/* =============================================================================
   08_target_scenario_modelling.sql
   -----------------------------------------------------------------------------
   BUSINESS QUESTIONS
     Q14  If every provider cut its 4-hour breaches by X%, when would England
          reach 78% and 82%?
     Q15  If improvement effort went to the providers furthest from target
          first, how many providers must reach 82% for England to hit 78%?
   TECHNIQUES  Recursive CTE to generate a scenario grid, running totals,
               first-row-meeting-condition pattern.
============================================================================= */

DROP VIEW IF EXISTS vw_target_scenarios;

/* -----------------------------------------------------------------------------
   Q14. Scenario grid: breach reductions from 0% to 50% in 5% steps.
   A recursive CTE builds the grid, so no helper "numbers" table is needed.
----------------------------------------------------------------------------- */
CREATE VIEW vw_target_scenarios AS
WITH RECURSIVE
steps (breach_reduction_pct) AS (
    SELECT 0
    UNION ALL
    SELECT breach_reduction_pct + 5 FROM steps WHERE breach_reduction_pct < 50
),
national AS (
    SELECT SUM(att_all) AS att_all, SUM(over4h_all) AS over4h_all,
           SUM(att_t1)  AS att_t1,  SUM(over4h_t1)  AS over4h_t1
    FROM vw_provider_metrics
)
SELECT
    s.breach_reduction_pct,
    CAST(ROUND(n.over4h_all * s.breach_reduction_pct / 100.0) AS INTEGER)   AS breaches_avoided_all_types,
    ROUND(100.0 * (n.att_all - n.over4h_all * (1 - s.breach_reduction_pct / 100.0)) / n.att_all, 2)
                                                                             AS projected_pct_all_types,
    ROUND(100.0 * (n.att_t1 - n.over4h_t1 * (1 - s.breach_reduction_pct / 100.0)) / n.att_t1, 2)
                                                                             AS projected_pct_type1,
    CASE WHEN 100.0 * (n.att_all - n.over4h_all * (1 - s.breach_reduction_pct / 100.0)) / n.att_all
              >= (SELECT pct_within_4h FROM ref_target WHERE target_code = 'OPERATIONAL_2026_27')
         THEN 'Meets 82%'
         WHEN 100.0 * (n.att_all - n.over4h_all * (1 - s.breach_reduction_pct / 100.0)) / n.att_all
              >= (SELECT pct_within_4h FROM ref_target WHERE target_code = 'OPERATIONAL_2025_26')
         THEN 'Meets 78%'
         ELSE 'Below 78%' END                                                AS target_status
FROM steps AS s
CROSS JOIN national AS n;

SELECT * FROM vw_target_scenarios;

-- Smallest uniform breach reduction that reaches each target
SELECT
    MIN(CASE WHEN target_status IN ('Meets 78%', 'Meets 82%') THEN breach_reduction_pct END) AS min_reduction_for_78pct,
    MIN(CASE WHEN target_status = 'Meets 82%' THEN breach_reduction_pct END)                 AS min_reduction_for_82pct
FROM vw_target_scenarios;

/* -----------------------------------------------------------------------------
   Q15. Targeted improvement. Each provider below 82% gets lifted to exactly
   82%; providers are taken in order of the biggest gain first. The running
   total shows when England's all-types figure crosses 78%.
   Output: the first 10 steps, plus the step where England crosses 78%.
----------------------------------------------------------------------------- */
WITH
target AS (
    SELECT pct_within_4h / 100.0 AS t FROM ref_target WHERE target_code = 'OPERATIONAL_2026_27'
),
national AS (
    SELECT SUM(att_all) AS att_all, SUM(within4h_all) AS within_all FROM vw_provider_metrics
),
gains AS (
    SELECT m.org_name, m.region, m.pct_within4h_all,
           t.t * m.att_all - m.within4h_all AS patients_gained
    FROM vw_provider_metrics AS m
    CROSS JOIN target AS t
    WHERE m.att_all > 0 AND 1.0 * m.within4h_all / m.att_all < t.t
),
cumulative AS (
    SELECT g.*,
           ROW_NUMBER() OVER (ORDER BY patients_gained DESC) AS providers_improved,
           SUM(patients_gained) OVER (ORDER BY patients_gained DESC
                                      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cum_gain
    FROM gains AS g
)
SELECT c.providers_improved,
       c.org_name,
       c.region,
       c.pct_within4h_all,
       CAST(ROUND(c.patients_gained) AS INTEGER)                               AS patients_gained,
       ROUND(100.0 * (n.within_all + c.cum_gain) / n.att_all, 2)               AS england_pct_after
FROM cumulative AS c
CROSS JOIN national AS n
WHERE c.providers_improved <= 10
   OR c.providers_improved = (SELECT MIN(providers_improved) FROM cumulative AS c2
                              WHERE 100.0 * (n.within_all + c2.cum_gain) / n.att_all >= 78)
ORDER BY c.providers_improved;
