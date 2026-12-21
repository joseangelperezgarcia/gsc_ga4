-- ============================================================
-- SEO KEYWORD SUMMARY
-- Aggregated keyword performance from SEO_KEYWORD_DAILY
-- ============================================================

DECLARE project_id STRING DEFAULT 'TU_PROYECTO';
DECLARE dataset_id STRING DEFAULT 'TU_DATASET';

DECLARE source_table STRING DEFAULT 'seo_keyword_daily';
DECLARE destination_table STRING DEFAULT 'seo_keyword_summary';

-- ============================================================
-- CREATE SUMMARY TABLE
-- ============================================================

EXECUTE IMMEDIATE FORMAT("""
CREATE OR REPLACE TABLE `%s.%s.%s` AS

SELECT
    keyword,

    -- Organic search performance
    SUM(clicks) AS total_clicks,
    SUM(impressions) AS total_impressions,

    SAFE_DIVIDE(
        SUM(clicks),
        SUM(impressions)
    ) AS ctr,

    -- Estimated conversions and revenue
    SUM(estimated_purchases) AS estimated_purchases,
    SUM(estimated_revenue) AS estimated_revenue,

    SAFE_DIVIDE(
        SUM(estimated_purchases),
        SUM(clicks)
    ) AS estimated_conversion_rate,

    SAFE_DIVIDE(
        SUM(estimated_revenue),
        SUM(clicks)
    ) AS estimated_revenue_per_click,

    -- Landing page information
    COUNT(DISTINCT landing_page) AS landing_pages,

    -- Date range
    MIN(date) AS first_date,
    MAX(date) AS last_date,

    COUNT(DISTINCT date) AS active_days

FROM `%s.%s.%s`

WHERE keyword IS NOT NULL
  AND keyword != ''

GROUP BY keyword

ORDER BY estimated_revenue DESC

""",
    project_id,
    dataset_id,
    destination_table,
    project_id,
    dataset_id,
    source_table
);

-- ============================================================
-- END
-- ============================================================
