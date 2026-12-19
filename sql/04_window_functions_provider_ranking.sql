/* =============================================================================
   04_window_functions_provider_ranking.sql
   -----------------------------------------------------------------------------
   BUSINESS QUESTIONS
     Q4  How does each Type 1 ED rank nationally and within its own region?
     Q5  Who are the top 3 and bottom 3 EDs in every region?
     Q6  What are the best, worst and median performance in each region?
     Q7  How concentrated are 4-hour breaches? (Pareto / 80-20 analysis)
   TECHNIQUES  RANK, DENSE_RANK, ROW_NUMBER, NTILE, PERCENT_RANK, CUME_DIST,
               LAG / LEAD, FIRST_VALUE / LAST_VALUE with explicit frames,
               named WINDOW clause, running totals, median without MEDIAN().
   SCOPE    Type 1 emergency departments only (att_t1 > 0), 121 providers.
============================================================================= */

DROP VIEW IF EXISTS vw_breach_pareto;

-- Q4. Full ranking table using a named WINDOW clause
SELECT
    org_code,
    org_name,
    region,
    att_t1,
    pct_within4h_t1,
    RANK()         OVER national                         AS national_rank,
    DENSE_RANK()   OVER national                         AS national_dense_rank,
    RANK()         OVER regional                         AS region_rank,
    NTILE(4)       OVER national                         AS performance_quartile,  -- 1 = best
    ROUND(PERCENT_RANK() OVER national_asc * 100, 1)     AS percentile,            -- 100 = best
    ROUND(CUME_DIST()    OVER national_asc * 100, 1)     AS pct_providers_at_or_below,
    ROUND(AVG(pct_within4h_t1) OVER region_all, 2)       AS region_avg_pct,
    ROUND(pct_within4h_t1 - AVG(pct_within4h_t1) OVER region_all, 2) AS diff_vs_region_avg_pp
FROM vw_provider_metrics
WHERE att_t1 > 0
WINDOW
    national     AS (ORDER BY pct_within4h_t1 DESC),
    national_asc AS (ORDER BY pct_within4h_t1 ASC),
    regional     AS (PARTITION BY region ORDER BY pct_within4h_t1 DESC),
    region_all   AS (PARTITION BY region)
ORDER BY national_rank;

-- Q5. Top 3 and bottom 3 EDs per region
--     (SQLite has no QUALIFY, so filter the window result in an outer query)
WITH ranked AS (
    SELECT region, org_name, att_t1, pct_within4h_t1,
           ROW_NUMBER() OVER (PARTITION BY region ORDER BY pct_within4h_t1 DESC, att_t1 DESC) AS rn_best,
           ROW_NUMBER() OVER (PARTITION BY region ORDER BY pct_within4h_t1 ASC,  att_t1 DESC) AS rn_worst
    FROM vw_provider_metrics
    WHERE att_t1 > 0
)
SELECT region,
       CASE WHEN rn_best <= 3 THEN 'Top ' || rn_best ELSE 'Bottom ' || rn_worst END AS position,
       org_name,
       att_t1,
       pct_within4h_t1
FROM ranked
WHERE rn_best <= 3 OR rn_worst <= 3
ORDER BY region, rn_best;

-- Q6. Best, worst and median per region
--     FIRST_VALUE / LAST_VALUE need a full frame, otherwise LAST_VALUE
--     only sees rows up to the current one (a classic interview trap).
WITH framed AS (
    SELECT region, org_name, pct_within4h_t1,
           FIRST_VALUE(org_name) OVER w AS best_ed,
           FIRST_VALUE(pct_within4h_t1) OVER w AS best_pct,
           LAST_VALUE(org_name)  OVER w AS worst_ed,
           LAST_VALUE(pct_within4h_t1)  OVER w AS worst_pct,
           ROW_NUMBER() OVER (PARTITION BY region ORDER BY pct_within4h_t1) AS rn,
           COUNT(*)     OVER (PARTITION BY region)                          AS n
    FROM vw_provider_metrics
    WHERE att_t1 > 0
    WINDOW w AS (PARTITION BY region ORDER BY pct_within4h_t1 DESC
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
)
SELECT region,
       MAX(n)                                                         AS type1_eds,
       MAX(best_ed)                                                   AS best_ed,
       MAX(best_pct)                                                  AS best_pct,
       MAX(worst_ed)                                                  AS worst_ed,
       MAX(worst_pct)                                                 AS worst_pct,
       ROUND(AVG(CASE WHEN rn IN ((n + 1) / 2, (n + 2) / 2) THEN pct_within4h_t1 END), 2) AS median_pct,
       ROUND(MAX(best_pct) - MAX(worst_pct), 2)                       AS within_region_range_pp
FROM framed
GROUP BY region
ORDER BY median_pct DESC;

-- LAG / LEAD: gap to the next-better and next-worse ED in the same region
SELECT region,
       org_name,
       pct_within4h_t1,
       LAG(org_name)  OVER w                                   AS next_better_ed,
       ROUND(LAG(pct_within4h_t1) OVER w - pct_within4h_t1, 2) AS gap_to_next_better_pp,
       ROUND(pct_within4h_t1 - LEAD(pct_within4h_t1) OVER w, 2) AS lead_over_next_worse_pp
FROM vw_provider_metrics
WHERE att_t1 > 0
WINDOW w AS (PARTITION BY region ORDER BY pct_within4h_t1 DESC)
ORDER BY region, pct_within4h_t1 DESC;

/* -----------------------------------------------------------------------------
   Q7. Pareto analysis of Type 1 four-hour breaches (exported view)
   Running total ordered by breach volume shows how few EDs carry most breaches.
----------------------------------------------------------------------------- */
CREATE VIEW vw_breach_pareto AS
SELECT
    ROW_NUMBER() OVER w_run                                            AS breach_rank,
    org_code,
    org_name,
    region,
    over4h_t1,
    SUM(over4h_t1) OVER w_run                                          AS cumulative_breaches,
    ROUND(100.0 * SUM(over4h_t1) OVER w_run / SUM(over4h_t1) OVER (), 2) AS cumulative_pct_breaches,
    ROUND(100.0 * ROW_NUMBER() OVER w_run / COUNT(*) OVER (), 2)       AS cumulative_pct_providers
FROM vw_provider_metrics
WHERE att_t1 > 0
WINDOW w_run AS (ORDER BY over4h_t1 DESC, org_code
                 ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW);

-- How many EDs account for 50% and 80% of all Type 1 breaches?
SELECT
    MIN(CASE WHEN cumulative_pct_breaches >= 50 THEN breach_rank END) AS eds_for_50pct_of_breaches,
    MIN(CASE WHEN cumulative_pct_breaches >= 80 THEN breach_rank END) AS eds_for_80pct_of_breaches,
    COUNT(*)                                                           AS total_type1_eds
FROM vw_breach_pareto;
