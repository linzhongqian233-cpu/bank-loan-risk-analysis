-- =============================================================
-- 06 迁徙率替代视图：账龄 × 状态分布矩阵（DuckDB 语法）
--
-- ⚠ 重要说明：
--   真正的迁徙率（Roll Rate）需要「逐月状态快照」——
--   即每笔贷款在每个月的 M0/M1/M2/M3 桶位置。
--   Lending Club 数据集只提供「当前终态」，没有过程数据，
--   因此无法计算真实的 M0→M1→M2 转移矩阵。
--
--   本文件给出的是可做的替代方案：
--   按账龄区间统计各状态占比，用于判断风险暴露窗口。
--   它回答的是「不同账龄的贷款，现在分别处在什么状态」，
--   而不是「有多少比例从 M1 迁到了 M2」。
--   两者不可混淆，报告中已明确标注口径差异。
-- =============================================================

WITH src AS (
    SELECT * FROM read_parquet('D:/datasets/processed/lc_accepted.parquet')
    WHERE loan_status NOT IN (
            'Does not meet the credit policy. Status:Fully Paid',
            'Does not meet the credit policy. Status:Charged Off')
      AND loan_status IS NOT NULL AND issue_d IS NOT NULL
),
b AS (
    SELECT
        loan_status,
        CASE WHEN loan_status IN ('Charged Off', 'Default') THEN 1 ELSE 0 END AS is_bad,
        CASE WHEN loan_status LIKE 'Late%' OR loan_status = 'In Grace Period' THEN 1 ELSE 0 END AS is_late,
        date_diff('month',
                  strptime(issue_d, '%b-%Y')::DATE,
                  COALESCE(CASE WHEN last_pymnt_d IS NULL OR last_pymnt_d = '' THEN NULL
                                ELSE strptime(last_pymnt_d, '%b-%Y')::DATE END,
                           DATE '2018-12-01')) AS mob
    FROM src
),
bucketed AS (
    SELECT
        CASE WHEN mob < 6  THEN '00-05'
             WHEN mob < 12 THEN '06-11'
             WHEN mob < 24 THEN '12-23'
             WHEN mob < 36 THEN '24-35'
             ELSE '36+' END AS 账龄区间,
        loan_status, is_bad, is_late
    FROM b
)
SELECT 账龄区间,
       COUNT(*)                                                          AS 笔数,
       ROUND(SUM(CASE WHEN loan_status = 'Fully Paid' THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 2) AS 已结清,
       ROUND(SUM(CASE WHEN loan_status = 'Current'    THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 2) AS 在还中,
       ROUND(SUM(is_late) * 100.0 / COUNT(*), 2)                                                  AS 逾期中,
       ROUND(SUM(is_bad)  * 100.0 / COUNT(*), 2)                                                  AS 已核销,
       -- 风险敞口：尚未结清且未核销的部分（仍需盯）
       ROUND(SUM(CASE WHEN loan_status NOT IN ('Fully Paid','Charged Off','Default')
                      THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 2)                                  AS 未决占比
FROM bucketed
GROUP BY 账龄区间
ORDER BY 账龄区间;
