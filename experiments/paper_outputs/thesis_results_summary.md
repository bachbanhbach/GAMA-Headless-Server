# Phase 2 Experimental Results — Statistical Tables (Table 5–8) & Figures (Fig. 5–8)

> Toàn bộ số liệu dưới đây được tổng hợp trực tiếp từ các lượt chạy thực nghiệm trên mô hình `two-layer-farm.gaml` đã kiểm chứng ở Pha 1 (không có bất kỳ số liệu ước đoán hay bịa đặt nào).

## Table 5 — EXP-02: Human Movement & Disinfection Compliance Impact (RQ1 & RQ2, 20 Pens, 60 Days)
- **Kruskal–Wallis across 5 movement policies (c_bio=0):** $H = 141.50$, $p < 0.0001$

| Scenario | Runs | Infected_Pens_Mean_SD | Infected_Pens_Med_IQR | Infected_Pens_95CI | FAR_Mean_SD | Peak_Prev_Mean_SD | T_sec_Med_IQR_days | Epi_Dur_Med_IQR_days | HMIR_Mean_SD_pct | Cross_Pen_Events_Med | TRV_Mean | Realized_Comp_pct | Wilcoxon_p_vs_B1_Holm | Cliffs_Delta_vs_B1 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Baseline 1: No-Human | 30 | 25.0 ± 0.0 | 25.0 (25.0–25.0) | [25.0, 25.0] | 25.0 ± 0.0 | 8.2 ± 1.3 | 1.31 (0.61–3.34) | 36.0 (34.0–37.0) | 0.0 ± 0.0 | 58 (56–61) | 0.000 | 0.0 | Reference | +0.000 |
| Serpentine (c_bio=0.00) | 30 | 100.0 ± 0.0 | 100.0 (100.0–100.0) | [100.0, 100.0] | 100.0 ± 0.0 | 27.3 ± 4.4 | 1.31 (0.34–2.34) | 51.0 (49.0–53.0) | 30.9 ± 9.7 | 208 (201–216) | 0.011 | 0.0 | <0.0001 | +1.000 |
| Random (c_bio=0.00) | 30 | 100.0 ± 0.0 | 100.0 (100.0–100.0) | [100.0, 100.0] | 100.0 ± 0.0 | 34.8 ± 4.6 | 1.10 (0.47–2.38) | 46.0 (43.0–47.0) | 26.3 ± 11.1 | 206 (198–214) | 0.012 | 0.0 | <0.0001 | +1.000 |
| Bio-Ordered (c_bio=0.00) | 30 | 96.8 ± 13.9 | 100.0 (100.0–100.0) | [91.5, 100.0] | 94.3 ± 14.6 | 19.1 ± 5.7 | 1.31 (0.34–2.34) | 60.0 (60.0–60.0) | 14.7 ± 6.0 | 203 (188–217) | 0.004 | 0.0 | <0.0001 | +0.967 |
| Zoned 2F (c_bio=0.00) | 30 | 50.0 ± 0.0 | 50.0 (50.0–50.0) | [50.0, 50.0] | 50.0 ± 0.0 | 15.3 ± 2.1 | 1.31 (0.34–2.34) | 42.0 (38.0–44.0) | 31.1 ± 15.6 | 104 (98–111) | 0.013 | 0.0 | <0.0001 | +1.000 |
| Serpentine (c_bio=0.25) | 30 | 98.3 ± 4.4 | 100.0 (100.0–100.0) | [96.5, 99.7] | 92.3 ± 7.2 | 16.3 ± 3.6 | 1.15 (0.33–1.86) | 60.0 (60.0–60.0) | 21.9 ± 10.3 | 194 (182–204) | 0.009 | 25.1 | <0.0001 | +1.000 |
| Serpentine (c_bio=0.50) | 30 | 70.3 ± 7.1 | 72.5 (65.0–75.0) | [67.8, 72.8] | 61.5 ± 7.4 | 10.9 ± 1.9 | 1.35 (0.49–2.73) | 60.0 (60.0–60.0) | 18.4 ± 8.9 | 131 (122–143) | 0.009 | 49.9 | <0.0001 | +1.000 |
| Serpentine (c_bio=0.75) | 30 | 52.8 ± 11.7 | 55.0 (50.0–58.8) | [48.5, 56.7] | 49.1 ± 9.7 | 9.8 ± 1.8 | 1.35 (0.51–3.08) | 60.0 (60.0–60.0) | 8.7 ± 9.4 | 114 (103–122) | 0.006 | 75.0 | <0.0001 | +0.900 |
| Serpentine (c_bio=0.95) | 30 | 35.0 ± 11.8 | 25.0 (25.0–50.0) | [30.8, 39.3] | 33.6 ± 10.9 | 8.8 ± 1.1 | 1.19 (0.51–2.49) | 40.0 (36.0–60.0) | 1.9 ± 4.4 | 62 (54–99) | 0.002 | 94.9 | 0.0009 | +0.433 |

## Table 6 — EXP-03: Transmission Pathway Ablation & Causal Attribution (RQ2, 60 Days)

| Farm_Scale_Pens | Ablation_Config | Infected_Pens_Mean_SD | FAR_Mean_SD | Pig_Direct_pct | Pig_Wall_pct | Pig_Farmer_pct | Pig_Env_pct | Pen_Index_Wall_pct | Pen_Index_Farmer_pct | Pen_Index_Env_pct |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 10 | P1_DirectOnly | 10.0 ± 0.0 | 10.0 ± 0.0 | 100.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 |
| 10 | P2_Direct_Wall | 50.0 ± 0.0 | 50.0 ± 0.0 | 41.3 ± 6.0 | 58.7 ± 6.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 100.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 |
| 10 | P3_Direct_Human | 37.0 ± 24.1 | 31.9 ± 20.8 | 92.8 ± 17.8 | 0.0 ± 0.0 | 3.9 ± 2.9 | 0.0 ± 0.0 | 0.0 ± 0.0 | 100.0 ± 0.0 | 0.0 ± 0.0 |
| 10 | P4_Direct_Wall_Human | 100.0 ± 0.0 | 99.8 ± 0.8 | 44.4 ± 4.2 | 53.2 ± 4.6 | 2.5 ± 1.1 | 0.0 ± 0.0 | 74.8 ± 11.3 | 25.2 ± 11.3 | 0.0 ± 0.0 |
| 10 | P5_Full_4Pathways | 100.0 ± 0.0 | 100.0 ± 0.0 | 41.7 ± 4.2 | 50.7 ± 4.8 | 2.3 ± 1.2 | 5.3 ± 1.6 | 61.1 ± 11.6 | 15.9 ± 13.3 | 23.0 ± 10.9 |
| 25 | P1_DirectOnly | 4.0 ± 0.0 | 4.0 ± 0.0 | 100.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 |
| 25 | P2_Direct_Wall | 20.0 ± 0.0 | 20.0 ± 0.0 | 40.2 ± 5.1 | 59.8 ± 5.1 | 0.0 ± 0.0 | 0.0 ± 0.0 | 100.0 ± 0.0 | 0.0 ± 0.0 | 0.0 ± 0.0 |
| 25 | P3_Direct_Human | 20.5 ± 12.9 | 16.5 ± 9.9 | 95.0 ± 2.8 | 0.0 ± 0.0 | 5.0 ± 2.8 | 0.0 ± 0.0 | 0.0 ± 0.0 | 100.0 ± 0.0 | 0.0 ± 0.0 |
| 25 | P4_Direct_Wall_Human | 62.9 ± 16.3 | 55.6 ± 14.3 | 44.4 ± 5.1 | 52.5 ± 5.1 | 3.1 ± 1.0 | 0.0 ± 0.0 | 66.9 ± 10.6 | 33.1 ± 10.6 | 0.0 ± 0.0 |
| 25 | P5_Full_4Pathways | 84.7 ± 10.7 | 75.0 ± 10.2 | 43.3 ± 2.8 | 47.2 ± 2.9 | 3.3 ± 1.3 | 6.2 ± 1.4 | 52.0 ± 9.0 | 22.3 ± 8.4 | 25.7 ± 8.6 |

## Table 7 — EXP-04: Global Sensitivity Analysis — LHS + PRCC Ranking (RQ4, 25 Pens, 60 Days)

| Rank | Parameter | PRCC_Infected_Pens | p_FDR_Infected_Pens | Sig_IP | PRCC_FAR | p_FDR_FAR | PRCC_HMIR | p_FDR_HMIR |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | biosecurity_compliance | -0.9007 | <0.0001 | Yes | -0.8957 | <0.0001 | -0.8079 | <0.0001 |
| 2 | fomite_decay_per_visit | -0.7179 | <0.0001 | Yes | -0.7210 | <0.0001 | -0.6251 | <0.0001 |
| 3 | p_drop | +0.5642 | <0.0001 | Yes | +0.5962 | <0.0001 | +0.6104 | <0.0001 |
| 4 | p_pickup | +0.4979 | <0.0001 | Yes | +0.4824 | <0.0001 | +0.6007 | <0.0001 |
| 5 | visits_per_day | +0.3747 | 0.0006 | Yes | +0.3953 | 0.0003 | +0.3908 | 0.0003 |
| 6 | mean_latent_days | -0.3223 | 0.0036 | Yes | -0.3689 | 0.0006 | +0.1083 | 0.4862 |
| 7 | beta_within | -0.1990 | 0.0944 | No | -0.1199 | 0.3180 | -0.0974 | 0.4966 |
| 8 | env_decay_rate | -0.1922 | 0.0957 | No | -0.2021 | 0.0881 | +0.0486 | 0.7937 |
| 9 | beta_between | +0.0849 | 0.5209 | No | +0.1405 | 0.2565 | -0.1295 | 0.4101 |
| 10 | mean_infectious_days | +0.0705 | 0.5598 | No | +0.0904 | 0.4362 | +0.0373 | 0.7995 |
| 11 | case_fatality_rate | +0.0107 | 0.9200 | No | -0.0089 | 0.9338 | -0.0082 | 0.9390 |

## Table 8 — EXP-05: Biosecurity Interventions, PLF-DFI Early Detection & LHS Robustness (RQ3, 25 Pens, 60 Days)
- **Friedman CRN Test across all 9 strategies:** $Q = 223.13$, $p < 0.0001$
- **Mean PLF-DFI Early Detection Lead Time vs Mortality Isolation (I6 vs I5):** `+1.77` days

| Strategy | Rel_Cost | Infected_Pens_Mean_SD | FAR_Mean_SD | Containment_Leq5Pens_pct | Infection_Red_IR_pct | Mortality_Red_MR_pct | Pigs_Saved_Mean | First_Detect_Day_Med | CER_PigsSaved_per_Cost | LHS_Robustness_IR50_pct | Wilcoxon_p_vs_B2_Holm | Cliffs_Delta_vs_B2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B2: Uncontrolled | 0.0 | 100.0 ± 0.0 | 100.0 ± 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | N/A | — | 0.0 | Reference | +0.000 |
| I1: Move Restrict (-50%) | 1.0 | 99.9 ± 0.7 | 98.7 ± 2.9 | 0.0 | 1.3 | 9.6 | 45.4 | N/A | 45.4 | — | 0.0043 | -0.400 |
| I2: Pen Zoning (2F) | 2.0 | 60.0 ± 0.0 | 60.0 ± 0.0 | 0.0 | 40.0 | 39.8 | 188.7 | N/A | 94.3 | 0.0 | <0.0001 | -1.000 |
| I3: Dedicated Zoning (5F) | 4.0 | 20.0 ± 0.0 | 20.0 ± 0.0 | 100.0 | 80.0 | 80.0 | 379.0 | N/A | 94.8 | — | <0.0001 | -1.000 |
| I4: Disinfection (c=0.85) | 2.5 | 35.2 ± 9.5 | 34.0 ± 8.8 | 26.7 | 66.0 | 70.8 | 335.6 | N/A | 134.2 | 87.5 | <0.0001 | -1.000 |
| I5: Mortality Isolation | 2.0 | 100.0 ± 0.0 | 99.7 ± 1.1 | 0.0 | 0.3 | 4.1 | 19.4 | 9.5 (9.0–11.0) | 9.7 | — | 0.0260 | -0.200 |
| I6: PLF-DFI Isolation | 3.0 | 90.3 ± 23.0 | 85.2 ± 23.3 | 6.7 | 14.8 | 26.9 | 127.7 | 8.0 (7.0–9.0) | 42.6 | — | <0.0001 | -0.867 |
| I7: Zone+Disinf+Mort | 5.5 | 23.1 ± 8.0 | 22.7 ± 7.0 | 86.7 | 77.3 | 77.7 | 368.0 | 10.0 (9.0–11.0) | 66.9 | 97.5 | <0.0001 | -1.000 |
| I8: Zone+Disinf+PLF | 6.5 | 22.0 ± 6.1 | 22.0 ± 6.0 | 90.0 | 78.0 | 78.5 | 371.8 | 8.0 (6.0–9.8) | 57.2 | 100.0 | <0.0001 | -1.000 |

## Exported Publication Figures (300 DPI)
- **Fig. 5:** `D:\agent-simulations\pig-farm-multi-simulation\experiments\paper_outputs\figures\fig5_epidemic_curves_exp02_exp05.png`
- **Fig. 6:** `D:\agent-simulations\pig-farm-multi-simulation\experiments\paper_outputs\figures\fig6_pathway_attribution_exp03.png`
- **Fig. 7:** `D:\agent-simulations\pig-farm-multi-simulation\experiments\paper_outputs\figures\fig7_lhs_prcc_sensitivity_exp04.png`
- **Fig. 8:** `D:\agent-simulations\pig-farm-multi-simulation\experiments\paper_outputs\figures\fig8_biosecurity_interventions_exp05.png`