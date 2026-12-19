/* =============================================================================
   07_reporting_views.sql
   -----------------------------------------------------------------------------
   PURPOSE  A dashboard-ready provider scorecard. It is exported to
            outputs/tables/provider_scorecard.csv for Power BI, Tableau or Excel,
            so the BI tool only does the visuals and SQL owns the logic.
   TECHNIQUES  View composition (one view reading others), RAG status rules
               driven by the target table, scalar subqueries, window ranks.
============================================================================= */

DROP VIEW IF EXISTS vw_provider_scorecard;

CREATE VIEW vw_provider_scorecard AS
WITH t AS (
    SELECT
        (SELECT pct_within_4h FROM ref_target WHERE target_code = 'OPERATIONAL_2026_27') AS target_green,
        (SELECT pct_within_4h FROM ref_target WHERE target_code = 'OPERATIONAL_2025_26') AS target_amber
)
SELECT
    m.org_code,
    m.org_name,
    m.region,
    m.org_category,
    m.att_all,
    m.att_t1,
    m.pct_within4h_all,
    m.pct_within4h_t1,
    m.t1_admission_rate_pct,
    m.dta_wait_12h_plus,
    m.pct_adm_waiting_12h_plus,
    RANK() OVER (ORDER BY m.pct_within4h_all DESC)                    AS national_rank_all_types,
    RANK() OVER (PARTITION BY m.region ORDER BY m.pct_within4h_all DESC) AS region_rank_all_types,
    NTILE(4) OVER (ORDER BY m.pct_within4h_t1 DESC)                   AS type1_quartile,
    f.funnel_status,
    -- RAG against the targets in ref_target (all-types basis, as NHS England reports trusts)
    CASE WHEN m.pct_within4h_all >= t.target_green THEN 'Green'
         WHEN m.pct_within4h_all >= t.target_amber THEN 'Amber'
         ELSE 'Red' END                                              AS rag_status,
    -- patients needed within 4h to reach the 82% target (0 if already met)
    MAX(0, CAST(ROUND(t.target_green / 100.0 * m.att_all - m.within4h_all + 0.4999) AS INTEGER))
                                                                      AS extra_patients_to_hit_82pct
FROM vw_provider_metrics AS m
JOIN vw_funnel_plot       AS f ON f.org_code = m.org_code
CROSS JOIN t
WHERE m.att_t1 > 0;

-- RAG distribution by region (pivoted)
SELECT region,
       SUM(rag_status = 'Green') AS green,
       SUM(rag_status = 'Amber') AS amber,
       SUM(rag_status = 'Red')   AS red,
       COUNT(*)                  AS type1_providers,
       ROUND(100.0 * SUM(rag_status = 'Green') / COUNT(*), 1) AS pct_green
FROM vw_provider_scorecard
GROUP BY region
ORDER BY pct_green DESC;

SELECT * FROM vw_provider_scorecard ORDER BY national_rank_all_types LIMIT 10;
