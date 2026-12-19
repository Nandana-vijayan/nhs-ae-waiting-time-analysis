/* =============================================================================
   05_statistical_analysis.sql
   -----------------------------------------------------------------------------
   BUSINESS QUESTIONS
     Q8   Which EDs are genuine statistical outliers, rather than just small
          and noisy? (Funnel plot: the method NHS analysts use to compare providers.)
     Q9   Which EDs are outliers by z-score and by the IQR (box-plot) rule?
     Q10  Is ED size, or admission rate, related to 4-hour performance?
          (Pearson correlation written in plain SQL.)
   TECHNIQUES  Binomial control limits with SQRT, standard deviation from
               window aggregates, quartiles via NTILE, correlation from sums.
============================================================================= */

DROP VIEW IF EXISTS vw_funnel_plot;

/* -----------------------------------------------------------------------------
   Q8. Funnel plot (exported view)
   For each ED with n Type 1 attendances, against the national proportion p:
       control limit = p +/- z * SQRT(p * (1 - p) / n)
   z = 1.96  -> 95% limits   (warning)
   z = 3.09  -> 99.8% limits (alarm / special-cause variation)
   A small ED naturally swings more, so its limits are wider. This stops
   small sites being labelled "worst in England" because of random noise.

   Overdispersion: with ~12,000 attendances per ED the plain binomial limits are
   very narrow, and most EDs fall outside them. Following Spiegelhalter (2005),
   the method used by NHS England / OHID, the standard error is inflated by
   SQRT(phi), where phi = mean of squared z-scores (z winsorised at +/-2.5 to
   stop extreme sites driving phi). The limits then show unusual variation
   beyond the normal system-wide spread.
----------------------------------------------------------------------------- */
CREATE VIEW vw_funnel_plot AS
WITH national AS (
    SELECT 1.0 * SUM(within4h_t1) / SUM(att_t1) AS p
    FROM vw_provider_metrics
),
base AS (
    SELECT m.org_code, m.org_name, m.region, m.att_t1,
           1.0 * m.within4h_t1 / m.att_t1                       AS prop,
           n.p,
           SQRT(n.p * (1 - n.p) / m.att_t1)                     AS se
    FROM vw_provider_metrics AS m
    CROSS JOIN national AS n
    WHERE m.att_t1 > 0
),
overdispersion AS (           -- phi from winsorised z-scores
    SELECT AVG(POWER(MIN(MAX((prop - p) / se, -2.5), 2.5), 2)) AS phi
    FROM base
),
limits AS (
    SELECT b.*, o.phi, b.se * SQRT(MAX(o.phi, 1)) AS se_adj
    FROM base AS b
    CROSS JOIN overdispersion AS o
)
SELECT
    org_code,
    org_name,
    region,
    att_t1,
    ROUND(100 * prop, 2)                        AS pct_within4h_t1,
    ROUND(100 * p, 2)                           AS england_pct,
    ROUND(phi, 2)                               AS overdispersion_phi,
    ROUND(100 * (p - 3.09 * se_adj), 2)         AS lower_99_8,
    ROUND(100 * (p - 1.96 * se_adj), 2)         AS lower_95,
    ROUND(100 * (p + 1.96 * se_adj), 2)         AS upper_95,
    ROUND(100 * (p + 3.09 * se_adj), 2)         AS upper_99_8,
    ROUND((prop - p) / se, 2)                   AS z_unadjusted,
    ROUND((prop - p) / se_adj, 2)               AS z_adjusted,
    CASE
        WHEN prop < p - 3.09 * se_adj THEN '1. Below 99.8% limit (concern)'
        WHEN prop < p - 1.96 * se_adj THEN '2. Below 95% limit (watch)'
        WHEN prop > p + 3.09 * se_adj THEN '5. Above 99.8% limit (exemplar)'
        WHEN prop > p + 1.96 * se_adj THEN '4. Above 95% limit (good)'
        ELSE                               '3. Within expected variation'
    END                                         AS funnel_status
FROM limits;

-- How many EDs fall in each band?
SELECT funnel_status,
       COUNT(*)                        AS eds,
       SUM(att_t1)                     AS type1_attendances,
       ROUND(AVG(pct_within4h_t1), 1)  AS avg_pct_within4h
FROM vw_funnel_plot
GROUP BY funnel_status
ORDER BY funnel_status;

-- The concern list for an operational review
SELECT org_name, region, att_t1, pct_within4h_t1, lower_95, lower_99_8, z_adjusted, funnel_status
FROM vw_funnel_plot
WHERE funnel_status LIKE '1.%' OR funnel_status LIKE '2.%'
ORDER BY z_adjusted
LIMIT 15;

/* -----------------------------------------------------------------------------
   Q9a. Z-scores across providers (SQLite has no STDEV(), so it is derived:
        variance = E[x^2] - E[x]^2, computed with window aggregates)
----------------------------------------------------------------------------- */
WITH stats AS (
    SELECT org_name, region, pct_within4h_t1,
           AVG(pct_within4h_t1) OVER ()                                    AS mean_pct,
           SQRT(AVG(pct_within4h_t1 * pct_within4h_t1) OVER ()
                - AVG(pct_within4h_t1) OVER () * AVG(pct_within4h_t1) OVER ()) AS sd_pct
    FROM vw_provider_metrics
    WHERE att_t1 > 0
)
SELECT org_name, region, pct_within4h_t1,
       ROUND(mean_pct, 2)                              AS mean_pct,
       ROUND(sd_pct, 2)                                AS sd_pct,
       ROUND((pct_within4h_t1 - mean_pct) / sd_pct, 2) AS z_score,
       CASE WHEN (pct_within4h_t1 - mean_pct) / sd_pct >  2 THEN 'High outlier'
            WHEN (pct_within4h_t1 - mean_pct) / sd_pct < -2 THEN 'Low outlier' END AS flag
FROM stats
WHERE ABS((pct_within4h_t1 - mean_pct) / sd_pct) > 2
ORDER BY z_score;

/* -----------------------------------------------------------------------------
   Q9b. IQR (box-plot) outliers. Quartile cut-points taken from NTILE(4).
----------------------------------------------------------------------------- */
WITH q AS (
    SELECT pct_within4h_t1, NTILE(4) OVER (ORDER BY pct_within4h_t1) AS quartile
    FROM vw_provider_metrics
    WHERE att_t1 > 0
),
bounds AS (
    SELECT MAX(CASE WHEN quartile = 1 THEN pct_within4h_t1 END) AS q1,
           MAX(CASE WHEN quartile = 3 THEN pct_within4h_t1 END) AS q3
    FROM q
)
SELECT m.org_name, m.region, m.pct_within4h_t1,
       b.q1, b.q3,
       ROUND(b.q1 - 1.5 * (b.q3 - b.q1), 2) AS lower_fence,
       ROUND(b.q3 + 1.5 * (b.q3 - b.q1), 2) AS upper_fence
FROM vw_provider_metrics AS m
CROSS JOIN bounds AS b
WHERE m.att_t1 > 0
  AND (m.pct_within4h_t1 < b.q1 - 1.5 * (b.q3 - b.q1)
    OR m.pct_within4h_t1 > b.q3 + 1.5 * (b.q3 - b.q1))
ORDER BY m.pct_within4h_t1;

/* -----------------------------------------------------------------------------
   Q10. Pearson correlation coefficient in plain SQL
   r = (n*Sxy - Sx*Sy) / SQRT((n*Sxx - Sx^2) * (n*Syy - Sy^2))
----------------------------------------------------------------------------- */
WITH pairs AS (
    SELECT 'ED size (Type 1 attendances) vs % within 4h' AS relationship,
           1.0 * att_t1 AS x, pct_within4h_t1 AS y
    FROM vw_provider_metrics WHERE att_t1 > 0
    UNION ALL
    SELECT 'Type 1 admission rate vs % within 4h',
           t1_admission_rate_pct, pct_within4h_t1
    FROM vw_provider_metrics WHERE att_t1 > 0
    UNION ALL
    SELECT '% admissions waiting 12h+ vs % within 4h',
           pct_adm_waiting_12h_plus, pct_within4h_t1
    FROM vw_provider_metrics WHERE att_t1 > 0 AND pct_adm_waiting_12h_plus IS NOT NULL
)
SELECT relationship,
       COUNT(*) AS n,
       ROUND((COUNT(*) * SUM(x * y) - SUM(x) * SUM(y))
             / SQRT((COUNT(*) * SUM(x * x) - SUM(x) * SUM(x))
                  * (COUNT(*) * SUM(y * y) - SUM(y) * SUM(y))), 3) AS pearson_r
FROM pairs
GROUP BY relationship;
