/**
 * Name: TwoLayerFarm
 * Description: Scientifically Rigorous Multi-Pen African Swine Fever (ASF) Multi-Agent Model.
 * Author: Pham Gia Bach
 *
 * Scientific Architecture (ODD-Compliant Upgrade):
 *   1. Four Causal Transmission Pathways (all time-step invariant with delta_t = epi_step_minutes / 1440 days):
 *      - Pathway 1 (direct): Within-pen pig-to-pig frequency-dependent transmission (beta_within)
 *      - Pathway 2 (wall):   Between-pen same-row slatted iron-bar wall transmission (beta_between, I & carcasses only)
 *      - Pathway 3 (farmer): Mechanistic human-mediated fomite vector with continuous fomite_load Vf in [0, 1],
 *                            structured feeding shifts, movement policies (none/serpentine/random/zoned/biosecurity_ordered),
 *                            mechanical decay (lambda_f), and disinfection compliance/efficacy (c_bio, eta_disinf)
 *      - Pathway 4 (env):    Pen-level environmental/trough viral reservoir (env_load in [0, 1]) with shedding & exponential decay
 *   2. ASF SEIR-D Biology (Guinat et al., 2016; Nielsen et al., 2017; Olesen et al., 2017):
 *      - S (0) -> E (1, latent ~4d, non-infectious) -> I (2, infectious ~5d) -> D (4, CFR u ~0.95) / R (3, immune 365 days)
 *      - Exact 1-year (365-day) post-recovery immunity verified with livestock domain experts
 *      - Supports Erlang/Gamma waiting times (realistic ASF) and Exponential waiting times (exact ODE benchmark in EXP-01)
 *   3. Precision Livestock Farming (PLF) Syndromic Early Detection & Biosecurity Containment:
 *      - Links individual feed-intake (DFI) drop during clinical/prodromal ASF (Nguyen-Ba et al., 2020; Pham & Le, 2024)
 *        to pen-level anomaly detection ("plf_dfi") vs clinical death detection ("mortality"), triggering pen isolation.
 *   4. Automated Scientific Telemetry:
 *      - Optional CSV export of daily herd series, causal infection event logs, and single-row run summary for EXP-01..05.
 *   5. Experiments:
 *      - TwoLayerFarm         (GUI): Interactive 2-layer visualization (Farm Overview + Pen Detail + 6 Charts)
 *      - TwoLayerFarmHeadless (GUI without displays): High-speed headless execution for batch / Cloud UQ runs
 */

model TwoLayerFarm

// =====================================================================
//                              IMPORTS
// =====================================================================
import './asf-pig-base.gaml'


// =====================================================================
//                          GLOBAL AGENT
// =====================================================================
global {
	// ==================== FARM LAYOUT CONSTANTS ====================
	float PEN_WIDTH <- 100.0;
	float PEN_HEIGHT <- 100.0;
	float PEN_GAP <- 2.0;
	float MARGIN_X <- 28.0;       // Wide outer margin for left/right perimeter corridors & biosecurity stations
	float MARGIN_Y <- 24.0;       // Top margin for Row-1 outer aisle corridor
	float ROW_GAP <- 45.0;
	float CORRIDOR_Y_OFFSET <- -12.0; // Farmer horizontal walkway strictly outside each pen's north wall
	float LEFT_CORRIDOR_X <- 12.0;
	float RIGHT_CORRIDOR_X <- 588.0;

	// ==================== IMAGE ASSETS (CACHED FOR GUI) ====================
	image_file pen_bg_img <- image_file("../includes/images/background.png");
	image_file pig_img <- image_file("../includes/images/pig.png");
	image_file pig_yellow_img <- image_file("../includes/images/pig_yellow.png");
	image_file pig_red_img <- image_file("../includes/images/pig_red.png");
	image_file pig_green_img <- image_file("../includes/images/pig_green.png");
	image_file farmer_img <- image_file("../includes/images/farmer.png");

	// ==================== FARM STRUCTURE CONFIGURATION ====================
	int NUM_PENS <- 20;                      // Scalable 1..100 pens (GUI slider 1..50)
	int PENS_PER_ROW <- 5;                   // Scalable 1..10+ pens/row to model diverse farm layouts
	int PIGS_PER_PEN <- 20;                  // Default 20 pigs per pen (Pham & Le, 2024)
	string initial_infected_pen_str <- "1";  // Comma-separated initial outbreak pens (e.g. "1" or "1, 10")
	int initial_infected_pen <- 1;           // First validated 1-indexed outbreak pen (backward compatibility)
	list<int> initial_infected_pens <- [1];  // Full deduplicated sorted list of 1-indexed initial outbreak pens
	string initial_infected_pens_label <- "1"; // Semicolon-separated label safe for CSV (e.g. "1;10")
	int initial_infected_pigs <- 1;          // Number of index infectious (I) pigs seeded per initial outbreak pen at Day 0
	int SIM_DAYS <- 60;                      // Simulation horizon in days (default 60 days)
	int sim_step_minutes <- 1;               // Minutes per simulation cycle (1 for smooth GUI; 15 or 60 for fast headless)
	int epi_step_minutes <- 15;              // Epidemiological update interval in minutes (1, 15, or 60; exact delta_t invariant)
	bool enable_pig_movement_sim <- true;    // Keep pig behavioral movement active in GUI (disabled in coarse headless ticks)
	int sim_minutes -> cycle * sim_step_minutes;

	// ==================== ASF EPIDEMIOLOGICAL PARAMETERS (Literature-Grounded) ====================
	float beta_within <- 1.05;               // Within-pen direct transmission rate (day^-1; Guinat 2016; Nielsen 2017)
	float beta_between <- 0.46;              // Adjacent slatted-wall transmission rate (day^-1; Guinat 2016; Ssematimba 2022)
	float beta_env <- 0.12;                  // Pen environmental/trough transmission rate at env_load=1 (day^-1)
	float mean_latent_days <- 4.0;           // Mean latent duration E->I (days; Guinat 2016)
	float mean_infectious_days <- 5.0;       // Mean infectious duration I->D/R (days; Guinat 2016; Olesen 2017)
	int latent_shape_k <- 16;                // Erlang shape k=16 -> SD ~1.0 day for mean 4d
	int infectious_shape_k <- 16;            // Erlang shape k=16 -> SD ~1.25 day for mean 5d
	bool exponential_waiting_times <- false; // Set true ONLY for Markovian ODE benchmark in EXP-01 (k=1)
	float case_fatality_rate <- 0.95;        // Virulent ASFV case fatality rate u (Guinat 2016; Olesen 2017)
	float immunity_days <- 365.0;            // 1-year (365-day) post-recovery immunity (advisor & livestock experts)
	float carcass_removal_hours <- 12.0;     // Delay before dead pig carcass is removed (hours; 0 = immediate)
	float carcass_infectivity_weight <- 0.25;// Relative infectivity of unremoved carcass vs live I pig (0 in pure ODE)

	// ==================== ENVIRONMENTAL RESERVOIR PARAMETERS ====================
	float env_shed_rate <- 0.30;             // Environmental shedding rate into pen reservoir (day^-1 at 100% I)
	float env_decay_rate <- 0.15;            // Viral decay in pen environment (day^-1, half-life ~4.6d; Olesen 2017)

	// ==================== PATHWAY ABLATION SWITCHES (EXP-01 & EXP-03) ====================
	bool enable_direct_pathway <- true;
	bool enable_wall_pathway <- true;
	bool enable_human_pathway <- true;
	bool enable_env_pathway <- true;

	// ==================== MECHANISTIC FARMER & BIOSECURITY PARAMETERS (EXP-02, 04, 05) ====================
	int NUM_FARMERS <- 2;                           // Number of workers (1..10)
	string farmer_movement_policy <- "serpentine";  // "none", "serpentine", "random", "zoned", "biosecurity_ordered"
	float visits_per_day <- 2.0;                    // Structured care shifts per day (1.0 .. 4.0)
	int visit_duration_min <- 6;                    // Visit duration per pen in minutes (d_visit)
	float p_pickup <- 0.40;                         // Fomite pickup intensity from infectious pen
	float p_drop <- 0.30;                           // Fomite transmission intensity to clean pen
	float fomite_pickup_gamma <- 0.15;              // Contact saturation rate (min^-1)
	float fomite_decay_per_visit <- 0.25;           // Mechanical fomite decay per pen transition (lambda_f)
	float fomite_decay_per_day <- 0.50;             // Natural viral decay on boots/tools between shifts (day^-1)
	float biosecurity_compliance <- 0.0;            // Probability farmer disinfects when exiting a pen (c_bio in [0,1])
	float disinfection_efficacy <- 0.90;            // Fraction of fomite_load removed on disinfection (eta_disinf in [0,1])
	float farmer_env_deposit_factor <- 0.15;        // Fraction of fomite transfer deposited into pen troughs/env

	// ==================== PLF EARLY DETECTION & PEN ISOLATION (EXP-05) ====================
	string detection_mode <- "none";         // "none", "mortality", "plf_dfi"
	float plf_dfi_drop_threshold <- 0.15;    // Trigger pen isolation when pen daily DFI drops >= 15% vs baseline
	int mortality_detect_threshold <- 1;     // Trigger pen isolation when cumulative deaths in pen >= threshold
	int detection_response_delay_days <- 0;  // Optional confirmation delay (days) before isolation takes effect
	bool isolate_blocks_wall <- true;        // Isolated pen receives temporary solid barrier/buffer blocking wall spread

	// ==================== EXPERIMENT LOGGING & REPRODUCIBILITY ====================
	bool enable_csv_export <- false;
	string scenario_name <- "default_asf";
	string output_dir <- "../includes/output";
	int run_seed <- 1;
	bool headless_mode <- false;

	// ==================== DYNAMIC LAYOUT & UI STATE ====================
	int num_cols <- 1;
	int num_rows <- 1;
	list<point> PEN_ORIGINS <- [];
	float ENV_WIDTH <- 600.0;
	float ENV_HEIGHT <- 200.0;
	geometry shape <- rectangle(600, 200);

	agent selected_pen <- nil;
	int selected_pen_id <- 1;

	float overview_cam_x <- 300.0;
	float overview_cam_y <- 200.0;
	float overview_cam_z <- 600.0;
	bool overview_cam_dynamic <- false;

	float detail_cam_x <- 300.0;
	float detail_cam_y <- 100.0;
	float detail_cam_z <- 130.0;
	bool detail_cam_dynamic <- false;

	bool farm_initialized <- false;
	bool first_load_frame <- true;

	// Daytime shift scheduler state
	int global_shift_counter <- 0;
	int next_global_shift_min <- 420;
	int global_shift_slot_idx <- 0;
	int global_shift_day_idx <- 0;

	// ==================== SCIENTIFIC TELEMETRY & CUMULATIVE METRICS ====================
	int total_pigs_initial <- 0;
	int cum_inf_direct <- 0;
	int cum_inf_wall <- 0;
	int cum_inf_farmer <- 0;
	int cum_inf_env <- 0;

	int src_pens_wall <- 0;
	int src_pens_farmer <- 0;
	int src_pens_env <- 0;
	int cross_pen_events <- 0;
	int gen1_secondary_from_index <- 0;

	int peak_I_count <- 0;
	int peak_day <- 0;
	int last_active_day <- 0;
	float time_to_first_secondary_pen_days <- -1.0;
	int first_detection_day <- -1;

	bool csv_headers_written <- false;
	bool summary_written <- false;
	string daily_csv_path <- "";
	string events_csv_path <- "";
	string summary_csv_path <- "";

	// ==================== INITIALIZATION ====================
	init {
		do setup_farm;
		first_load_frame <- true;
	}

	// ==================== MATHEMATICAL SAMPLING HELPERS ====================
	/**
	 * Exact Erlang(k, mean = mean_days) sampler in minutes.
	 * k = 1 produces exact Exponential(1/mean_days) matching Markovian ODE SEIR.
	 * k = 16 produces Gamma-like ASF duration with SD = mean_days / 4 (Guinat et al., 2016).
	 */
	float sample_erlang_minutes (float mean_days, int k_shape) {
		int k <- max(1, k_shape);
		float scale_days <- max(0.05, mean_days) / float(k);
		float sum_days <- 0.0;
		loop times: k {
			float u_rnd <- max(1e-9, rnd(0.0, 1.0));
			sum_days <- sum_days - scale_days * ln(u_rnd);
		}
		return max(1.0, sum_days * 1440.0);
	}

	// ==================== VALIDATE MULTI-PEN INITIAL OUTBREAK INPUT ====================
	/**
	 * Parses comma-separated 1-indexed pen IDs (e.g. "1" or "1, 10" or "1, 5, 12").
	 * - strict_mode = false (used in GUI on_change): tolerates trailing comma/spaces while user is typing.
	 * - strict_mode = true  (used in setup_farm): strictly validates full list and rejects empty/malformed input.
	 * - In headless_mode: parses initial_infected_pen_str if non-empty; otherwise uses single initial_infected_pen.
	 */
	bool validate_initial_infected_pen (bool strict_mode) {
		string raw <- initial_infected_pen_str;
		int len <- length(raw);

		// Headless fallback: if initial_infected_pen_str is empty, use legacy single int initial_infected_pen
		if (headless_mode and len = 0) {
			int clamped <- max(1, min(NUM_PENS, initial_infected_pen));
			initial_infected_pen <- clamped;
			initial_infected_pens <- [clamped];
			initial_infected_pens_label <- string(clamped);
			return true;
		}

		if (len = 0) {
			if (strict_mode and !headless_mode) {
				do tell("Invalid input! Initial Infected Pens cannot be empty.\nEnter one or more pen IDs (1 to " + NUM_PENS + "), e.g. '1' or '1, 10'.");
			}
			return false;
		}

		list<string> valid_digits <- ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"];
		list<int> parsed <- [];
		string cur_token <- "";
		bool seen_space_after_digit <- false;
		string last_non_space <- "";

		loop idx from: 0 to: len - 1 {
			string ch <- copy_between(raw, idx, idx + 1);
			if (ch in valid_digits) {
				if (seen_space_after_digit) {
					if (!headless_mode) {
						do tell("Invalid input: '" + raw + "'!\nPlease separate pen IDs with commas (e.g. '1, 10').");
					}
					return false;
				}
				cur_token <- cur_token + ch;
				last_non_space <- ch;
			} else if (ch = " " or ch = "\t") {
				if (length(cur_token) > 0) {
					seen_space_after_digit <- true;
				}
			} else if (ch = ",") {
				if (length(cur_token) = 0) {
					if (strict_mode and !headless_mode) {
						do tell("Invalid input: '" + raw + "'!\nUnexpected comma. Example syntax: '1, 10'.");
					}
					return false;
				}
				int val <- int(cur_token);
				if (val < 1 or val > NUM_PENS) {
					if (!headless_mode) {
						do tell("Invalid pen ID: " + val + "!\nEach pen ID must be between 1 and " + NUM_PENS + ".");
					}
					return false;
				}
				if (!(val in parsed)) {
					parsed <+ val;
				}
				cur_token <- "";
				seen_space_after_digit <- false;
				last_non_space <- ",";
			} else {
				if (!headless_mode) {
					do tell("Invalid character '" + ch + "' in '" + raw + "'!\nUse digits and commas only (e.g. '1, 10').");
				}
				return false;
			}
		}

		if (length(cur_token) > 0) {
			int val <- int(cur_token);
			if (val < 1 or val > NUM_PENS) {
				if (!headless_mode) {
					do tell("Invalid pen ID: " + val + "!\nEach pen ID must be between 1 and " + NUM_PENS + ".");
				}
				return false;
			}
			if (!(val in parsed)) {
				parsed <+ val;
			}
		} else if (last_non_space = ",") {
			if (strict_mode) {
				if (!headless_mode) {
					do tell("Invalid input: '" + raw + "'!\nRemove the trailing comma (e.g. '1, 10').");
				}
				return false;
			}
		}

		if (empty(parsed)) {
			if (strict_mode and !headless_mode) {
				do tell("Invalid input! Please enter at least one pen ID from 1 to " + NUM_PENS + " (e.g. '1, 10').");
			}
			return false;
		}

		parsed <- parsed sort_by (each);
		initial_infected_pens <- parsed;
		initial_infected_pen <- parsed[0];

		// Build semicolon-separated label safe for CSV columns (e.g. "1;10")
		string lbl <- "";
		loop k from: 0 to: length(parsed) - 1 {
			lbl <- lbl + (k > 0 ? ";" : "") + string(parsed[k]);
		}
		initial_infected_pens_label <- lbl;
		return true;
	}

	// ==================== ZONE & CORRIDOR WAYPOINT BUILDER ====================
	/**
	 * Computes realistic staffing upper bound coupled to farm scale:
	 * at most 1 worker per full row and at least 4 pens per worker (capped at 10).
	 */
	int get_max_realistic_farmers {
		int by_rows <- max(1, num_rows);
		int by_pens <- max(1, int(NUM_PENS / 4));
		return max(1, min(10, min(by_rows, by_pens)));
	}

	/**
	 * Returns realistic daytime shift-start minutes within a 24h day (06:00-18:00)
	 * for integer care shift frequencies (1, 2, 3, 4 shifts/day).
	 */
	list<int> get_daytime_shift_minutes {
		if (visits_per_day <= 1.25) {
			return [420];                     // 1 shift/day: 07:00
		} else if (visits_per_day <= 2.25) {
			return [420, 930];                // 2 shifts/day: 07:00 & 15:30
		} else if (visits_per_day <= 3.25) {
			return [390, 690, 990];           // 3 shifts/day: 06:30, 11:30, 16:30
		} else {
			return [360, 600, 840, 1050];     // 4 shifts/day: 06:00, 10:00, 14:00, 17:30
		}
	}

	/**
	 * Returns the external aisle point strictly outside pen_idx's north boundary.
	 */
	point pen_aisle_point (int pen_idx) {
		return PEN_ORIGINS[pen_idx] + {PEN_WIDTH / 2.0, CORRIDOR_Y_OFFSET};
	}

	/**
	 * Universal Manhattan perimeter-corridor router (generalizes original corner1/corner2 design):
	 * Guarantees Farmers NEVER cross through the interior of any pig pen under ANY movement policy
	 * (serpentine, zoned, random, biosecurity_ordered, or returning to Biosecurity Rest Station).
	 */
	list<point> build_corridor_route (point from_pt, point to_pt) {
		list<point> pts <- [];
		if (abs(from_pt.y - to_pt.y) <= 1.5) {
			// Same horizontal row corridor (or both already aligned on same aisle)
			pts <+ to_pt;
			return pts;
		}
		// Pick the shorter outer vertical perimeter corridor (left vs right outside all pens)
		float cost_left <- abs(from_pt.x - LEFT_CORRIDOR_X) + abs(to_pt.x - LEFT_CORRIDOR_X);
		float cost_right <- abs(from_pt.x - RIGHT_CORRIDOR_X) + abs(to_pt.x - RIGHT_CORRIDOR_X);
		float side_x <- (cost_left <= cost_right) ? LEFT_CORRIDOR_X : RIGHT_CORRIDOR_X;

		if (abs(from_pt.x - side_x) > 1.5) {
			pts <+ {side_x, from_pt.y}; // Corner 1: exit current row horizontally to outer corridor
		}
		pts <+ {side_x, to_pt.y};       // Corner 2: travel vertically along outer perimeter corridor
		if (abs(to_pt.x - side_x) > 1.5) {
			pts <+ to_pt;               // Enter target row's horizontal aisle to reach target pen
		}
		return pts;
	}

	list<int> build_serpentine_order (list<int> pen_indices) {
		list<int> ordered <- [];
		if (empty(pen_indices)) {
			return ordered;
		}
		// Group by row, alternating left-to-right and right-to-left
		loop r from: 0 to: num_rows - 1 {
			list<int> row_pens <- pen_indices where (int(each / PENS_PER_ROW) = r);
			if (!empty(row_pens)) {
				row_pens <- row_pens sort_by (each);
				if (r mod 2 = 1) {
					row_pens <- reverse(row_pens);
				}
				ordered <- ordered + row_pens;
			}
		}
		return ordered;
	}

	list<int> build_ordered_queue (list<int> targets) {
		if (empty(targets)) {
			list<int> empty_q <- [];
			return empty_q;
		}
		if (farmer_movement_policy = "biosecurity_ordered") {
			list<int> clean_first <- targets where (PigPen[each].dead_count = 0 and PigPen[each].dfi_drop_ratio < plf_dfi_drop_threshold);
			list<int> suspect_last <- targets where (PigPen[each].dead_count > 0 or PigPen[each].dfi_drop_ratio >= plf_dfi_drop_threshold);
			list<int> combined <- build_serpentine_order(clean_first) + build_serpentine_order(suspect_last);
			return combined;
		}
		return build_serpentine_order(targets);
	}

	/**
	 * Dispatches a coordinated daytime shift to active Farmer(s) so:
	 *   - Total visits per pen per day is strictly controlled by visits_per_day across ALL policies
	 *   - Every worker works every day (zero frozen/idle workers waiting multiple days)
	 *   - Workers never overlap on the same pen during random/rotating shifts
	 */
	action dispatch_farm_shift {
		if (farmer_movement_policy = "none" or empty(Farmer)) {
			return;
		}
		list<Farmer> workers <- Farmer sort_by (each.farmer_id);
		int n_f <- length(workers);
		list<int> daily_slots <- get_daytime_shift_minutes();
		int n_slots <- length(daily_slots);
		int shift_idx <- global_shift_counter;
		global_shift_counter <- global_shift_counter + 1;

		// Build active (non-isolated) pen list once for all unzoned policies
		list<int> all_active <- [];
		loop p_i from: 0 to: NUM_PENS - 1 {
			if (!PigPen[p_i].is_isolated) {
				all_active <+ p_i;
			}
		}

		if (farmer_movement_policy = "zoned") {
			// Strict biosecurity zoning: every worker simultaneously patrols ONLY their assigned rows
			loop w over: workers {
				list<int> active_z <- w.assigned_pens where (!PigPen[each].is_isolated);
				list<int> q_zone <- build_serpentine_order(active_z);
				ask w {
					do start_shift_with_queue(q_zone);
				}
			}
		} else if (farmer_movement_policy = "random") {
			// Unzoned random: shuffle all active pens once and split evenly among all n_f workers simultaneously
			list<int> shuffled <- shuffle(all_active);
			int total_act <- length(shuffled);
			loop f_r from: 0 to: n_f - 1 {
				int start_k <- int((f_r * total_act) / n_f);
				int end_k <- int(((f_r + 1) * total_act) / n_f) - 1;
				list<int> sub_q <- [];
				if (end_k >= start_k) {
					loop k from: start_k to: end_k {
						sub_q <+ shuffled[k];
					}
				}
				Farmer wr <- workers[f_r];
				ask wr {
					do start_shift_with_queue(sub_q);
				}
			}
		} else {
			// "serpentine" or "biosecurity_ordered" (Unzoned shared barn)
			if (n_f = 1) {
				list<int> q_single <- build_ordered_queue(all_active);
				Farmer w0 <- workers[0];
				ask w0 {
					do start_shift_with_queue(q_single);
				}
			} else if (n_f <= n_slots) {
				// Rotating full-barn daytime shifts (e.g., 2 farmers & 2 shifts/day: F1 takes 07:00, F2 takes 15:30)
				int active_f <- shift_idx mod n_f;
				list<int> q_full <- build_ordered_queue(all_active);
				Farmer w_rot <- workers[active_f];
				ask w_rot {
					do start_shift_with_queue(q_full);
				}
			} else {
				// More workers than daily shifts (e.g., 4 workers on 40 pens with 2 shifts/day):
				// All workers operate simultaneously each shift on row-blocks that ROTATE across shifts (unzoned!)
				loop f_b from: 0 to: n_f - 1 {
					int block_id <- ((f_b + shift_idx) mod n_f) + 1;
					list<int> block_active <- all_active where (PigPen[each].zone_id = block_id);
					list<int> q_blk <- build_ordered_queue(block_active);
					Farmer w_blk <- workers[f_b];
					ask w_blk {
						do start_shift_with_queue(q_blk);
					}
				}
			}
		}
	}

	reflex schedule_farm_shifts when: farm_initialized and farmer_movement_policy != "none" and !empty(Farmer) {
		int cur_min <- sim_minutes;
		if (cur_min >= next_global_shift_min) {
			do dispatch_farm_shift;

			// Compute next shift timestamp (daytime slots for standard rates; exact interval for fractional LHS rates)
			bool is_int_rate <- (abs(visits_per_day - float(round(visits_per_day))) < 0.05) and (visits_per_day >= 1.0) and (visits_per_day <= 4.0);
			if (is_int_rate) {
				list<int> slots <- get_daytime_shift_minutes();
				global_shift_slot_idx <- global_shift_slot_idx + 1;
				if (global_shift_slot_idx >= length(slots)) {
					global_shift_slot_idx <- 0;
					global_shift_day_idx <- global_shift_day_idx + 1;
				}
				next_global_shift_min <- global_shift_day_idx * 1440 + slots[global_shift_slot_idx];
			} else {
				int step_gap <- max(120, int(round(1440.0 / max(0.25, visits_per_day))));
				next_global_shift_min <- next_global_shift_min + step_gap;
			}
		}
	}

	// ==================== SET CONFIGURATION / FARM BUILDER ====================
	action setup_farm {
		first_load_frame <- false;

		NUM_PENS <- max(1, min(100, NUM_PENS));
		PENS_PER_ROW <- max(1, min(NUM_PENS, PENS_PER_ROW));
		PIGS_PER_PEN <- max(1, PIGS_PER_PEN);
		sim_step_minutes <- max(1, min(60, sim_step_minutes));
		epi_step_minutes <- max(sim_step_minutes, min(60, epi_step_minutes));

		if (!validate_initial_infected_pen(true)) {
			return;
		}

		// --- Destroy existing agents ---
		ask FarmPig { do die; }
		ask PenTrough { do die; }
		ask PigPen { do die; }
		ask Farmer { do die; }
		selected_pen <- nil;

		// --- Reset telemetry counters ---
		cum_inf_direct <- 0;
		cum_inf_wall <- 0;
		cum_inf_farmer <- 0;
		cum_inf_env <- 0;
		src_pens_wall <- 0;
		src_pens_farmer <- 0;
		src_pens_env <- 0;
		cross_pen_events <- 0;
		gen1_secondary_from_index <- 0;
		peak_I_count <- 0;
		peak_day <- 0;
		last_active_day <- 0;
		time_to_first_secondary_pen_days <- -1.0;
		first_detection_day <- -1;
		csv_headers_written <- false;
		summary_written <- false;

		// --- Grid dimensions & outer perimeter walkway coordinates ---
		num_cols <- min(NUM_PENS, PENS_PER_ROW);
		num_rows <- int(ceil(float(NUM_PENS) / float(PENS_PER_ROW)));

		ENV_WIDTH <- MARGIN_X * 2.0 + num_cols * PEN_WIDTH + max(0, num_cols - 1) * PEN_GAP;
		ENV_HEIGHT <- MARGIN_Y + num_rows * PEN_HEIGHT + max(0, num_rows - 1) * ROW_GAP + 45.0;
		LEFT_CORRIDOR_X <- max(6.0, MARGIN_X - 14.0);
		RIGHT_CORRIDOR_X <- ENV_WIDTH - max(6.0, MARGIN_X - 14.0);
		shape <- rectangle(ENV_WIDTH, ENV_HEIGHT);

		// --- Scale-coupled staffing guardrail (prevents overcrowding e.g. 10 farmers on 20 pens) ---
		int max_f_allowed <- get_max_realistic_farmers();
		int effective_farmers <- (farmer_movement_policy = "none" or NUM_FARMERS <= 0) ? 0 : max(1, min(NUM_FARMERS, max_f_allowed));
		if (!headless_mode and farmer_movement_policy != "none" and NUM_FARMERS > max_f_allowed) {
			do tell("Staffing auto-scaled: " + NUM_PENS + " pens (" + num_rows + " rows) supports at most " + max_f_allowed
				+ " realistic farmers (min 1 full row & >=4 pens/farmer).\nAdjusted Number of Farmers from "
				+ NUM_FARMERS + " to " + effective_farmers + ".");
			NUM_FARMERS <- effective_farmers;
		}

		// --- Pen origins ---
		PEN_ORIGINS <- [];
		loop i from: 0 to: NUM_PENS - 1 {
			int row <- int(i / PENS_PER_ROW);
			int col <- i mod PENS_PER_ROW;
			float ox <- MARGIN_X + col * (PEN_WIDTH + PEN_GAP);
			float oy <- MARGIN_Y + row * (PEN_HEIGHT + ROW_GAP);
			PEN_ORIGINS <+ {ox, oy};
		}

		// --- Whole-row zone assignments (guarantees each zone owns intact slatted-wall rows!) ---
		int effective_zones <- max(1, min(num_rows, max(1, effective_farmers)));

		// --- Create PigPen macro agents ---
		loop i from: 0 to: NUM_PENS - 1 {
			int p_row <- int(i / PENS_PER_ROW);
			int z_id <- int((p_row * effective_zones) / num_rows) + 1;
			create PigPen number: 1 {
				pen_id <- i + 1;
				zone_id <- z_id;
				pen_origin <- PEN_ORIGINS[i];
				location <- pen_origin + {PEN_WIDTH / 2.0, PEN_HEIGHT / 2.0};
				is_index_pen <- (pen_id in initial_infected_pens);
				pen_type <- is_index_pen ? "Index Pen" : "Normal";
				env_load <- 0.0;
				is_isolated <- false;
				isolated_day <- -1;
				detected_day <- -1;
				first_infected_cycle <- -1;
				first_infection_source <- "none";
				ever_infected <- false;
			}
		}

		// --- Create FarmPigs & PenTroughs for each pen ---
		int inf_k <- exponential_waiting_times ? 1 : infectious_shape_k;
		loop i from: 0 to: NUM_PENS - 1 {
			point origin <- PEN_ORIGINS[i];
			PigPen this_pen <- PigPen[i];
			bool is_outbreak_pen <- (this_pen.pen_id in initial_infected_pens);
			int seed_count <- is_outbreak_pen ? min(PIGS_PER_PEN, max(0, initial_infected_pigs)) : 0;

			loop j from: 0 to: PIGS_PER_PEN - 1 {
				bool is_index_pig <- (j < seed_count);
				create FarmPig number: 1 returns: new_pig {
					id <- i * PIGS_PER_PEN + j;
					pen_id <- i + 1;
					my_pen <- this_pen;
					pen_offset <- origin;
					movement_active <- enable_pig_movement_sim;
					location <- get_relax_loc();
					k1 <- 0.42;
					k2 <- 1.59;
					immunity_duration_minutes <- immunity_days * 1440.0;

					if (is_index_pig) {
						seir <- 2; // Seeded directly as Infectious (I) at Day 0 (Guinat et al. seeder protocol)
						infect_time <- 0.0;
						target_infect_minutes <- myself.sample_erlang_minutes(mean_infectious_days, inf_k);
						ever_infected <- true;
						infection_source <- "index";
						source_pen_id <- pen_id;
						infector_id <- -1;
						generation <- 0;
						infected_day <- 0;
					}
				}
				this_pen.my_pigs <- this_pen.my_pigs + new_pig;
			}

			if (seed_count > 0) {
				this_pen.ever_infected <- true;
				this_pen.first_infected_cycle <- 0;
				this_pen.first_infection_source <- "index";
			}

			// 5 troughs per pen matching background.png
			loop j from: 0 to: 4 {
				create PenTrough number: 1 returns: new_trough {
					pen_id <- i + 1;
					my_pen <- this_pen;
					location <- origin + trough_locs[j];
				}
				this_pen.my_troughs <- this_pen.my_troughs + new_trough;
			}

			ask this_pen {
				do refresh_stats;
			}
		}

		total_pigs_initial <- length(FarmPig);
		peak_I_count <- FarmPig count (each.seir = 2);
		peak_day <- 0;

		// --- Initialize global daytime shift scheduler ---
		global_shift_counter <- 0;
		global_shift_slot_idx <- 0;
		global_shift_day_idx <- 0;
		bool is_int_vpd <- (abs(visits_per_day - float(round(visits_per_day))) < 0.05) and (visits_per_day >= 1.0) and (visits_per_day <= 4.0);
		if (is_int_vpd) {
			list<int> init_slots <- get_daytime_shift_minutes();
			next_global_shift_min <- init_slots[0];
		} else {
			next_global_shift_min <- 420;
		}

		// --- Create Mechanistic Farmer Agents at Separated Outer Biosecurity Stations ---
		if (farmer_movement_policy != "none" and effective_farmers > 0) {
			loop f_idx from: 0 to: effective_farmers - 1 {
				list<int> my_assigned <- [];
				if (farmer_movement_policy = "zoned") {
					loop p_idx from: 0 to: NUM_PENS - 1 {
						if (PigPen[p_idx].zone_id = (f_idx + 1)) {
							my_assigned <+ p_idx;
						}
					}
					if (empty(my_assigned)) {
						my_assigned <- [f_idx mod NUM_PENS];
					}
				} else {
					loop p_idx from: 0 to: NUM_PENS - 1 {
						my_assigned <+ p_idx;
					}
				}

				// Separate docking stations along the outer left perimeter walkway (never overlapping, never inside pens!)
				int first_pen_idx <- my_assigned[0];
				point station_pt <- (farmer_movement_policy = "zoned")
					? {LEFT_CORRIDOR_X, PEN_ORIGINS[first_pen_idx].y + CORRIDOR_Y_OFFSET}
					: {LEFT_CORRIDOR_X, min(ENV_HEIGHT - 20.0, MARGIN_Y + CORRIDOR_Y_OFFSET + float(f_idx) * 22.0)};

				create Farmer number: 1 {
					farmer_id <- f_idx + 1;
					zone_id <- (farmer_movement_policy = "zoned") ? (f_idx + 1) : 0;
					assigned_pens <- my_assigned;
					home_loc <- station_pt;
					location <- station_pt;
					target_loc <- station_pt;
					current_pen_idx <- -1;
					state <- "idle";
					fomite_load <- 0.0;
					has_pathogen <- false;
				}
			}
		}

		// --- Overview & Detail cameras ---
		// Shift overview camera slightly up & back so the compact top-left HUD stays clear of Row-1 pens
		overview_cam_x <- ENV_WIDTH / 2.0;
		overview_cam_y <- ENV_HEIGHT / 2.0 - min(65.0, max(28.0, ENV_HEIGHT * 0.09));
		overview_cam_z <- max(ENV_WIDTH * 1.65, ENV_HEIGHT * 1.68);
		overview_cam_dynamic <- true;

		if (!empty(PigPen)) {
			int target_idx <- min(max(selected_pen_id - 1, 0), length(PigPen) - 1);
			selected_pen <- PigPen[target_idx];
			selected_pen_id <- PigPen[target_idx].pen_id;
			detail_cam_x <- PigPen[target_idx].location.x;
			detail_cam_y <- PigPen[target_idx].location.y;
		} else {
			selected_pen <- nil;
			detail_cam_x <- ENV_WIDTH / 2.0;
			detail_cam_y <- ENV_HEIGHT / 2.0;
		}
		detail_cam_z <- 130.0;
		detail_cam_dynamic <- true;

		farm_initialized <- true;

		// --- Initialize CSV files if enabled ---
		if (enable_csv_export) {
			do init_csv_files;
			do log_daily_csv(0);
		}
	}

	action select_pen_by_id (int pid) {
		if (!empty(PigPen)) {
			int clamped_id <- min(max(pid, 1), length(PigPen));
			selected_pen_id <- clamped_id;
			PigPen p <- PigPen[clamped_id - 1];
			selected_pen <- p;
			detail_cam_x <- p.location.x;
			detail_cam_y <- p.location.y;
			detail_cam_z <- 130.0;
			detail_cam_dynamic <- true;
		}
	}

	// ==================== CENTRAL CAUSAL INFECTION HANDLER ====================
	/**
	 * Transitions a susceptible FarmPig (seir=0) to Exposed (seir=1), updates exact causal
	 * pathway counters, pen-level index attribution, generation tracking, and writes to events CSV.
	 */
	action expose_pig_causal (FarmPig victim, PigPen pen_obj, string src, int src_pen, int inf_id, int gen) {
		if (victim = nil or victim.seir != 0) {
			return;
		}
		int lat_k <- exponential_waiting_times ? 1 : latent_shape_k;
		int cur_min <- sim_minutes;
		int cur_day <- int(cur_min / 1440);

		victim.seir <- 1;
		victim.expose_time <- 0.0;
		victim.target_expose_minutes <- sample_erlang_minutes(mean_latent_days, lat_k);
		victim.expose_count_per_day <- victim.expose_count_per_day + 1;
		victim.ever_infected <- true;
		victim.just_exposed <- true;
		victim.infection_source <- src;
		victim.source_pen_id <- src_pen;
		victim.infector_id <- inf_id;
		victim.generation <- gen;
		victim.infected_day <- cur_day;

		// Individual-level pathway counters
		if (src = "direct") {
			cum_inf_direct <- cum_inf_direct + 1;
		} else if (src = "wall") {
			cum_inf_wall <- cum_inf_wall + 1;
		} else if (src = "farmer") {
			cum_inf_farmer <- cum_inf_farmer + 1;
		} else if (src = "env") {
			cum_inf_env <- cum_inf_env + 1;
		}

		// Generation-1 empirical R0 counter (secondary cases directly from index pig(s))
		if (gen = 1) {
			gen1_secondary_from_index <- gen1_secondary_from_index + 1;
		}

		// Cross-pen event & Pen-level first invasion attribution
		if (src_pen > 0 and src_pen != pen_obj.pen_id) {
			cross_pen_events <- cross_pen_events + 1;
		}

		bool first_in_pen <- false;
		if (!pen_obj.ever_infected) {
			first_in_pen <- true;
			pen_obj.ever_infected <- true;
			pen_obj.first_infected_cycle <- cur_min;
			pen_obj.first_infection_source <- src;
			pen_obj.pen_type <- "Infected (" + src + ")";

			if (!(pen_obj.pen_id in initial_infected_pens)) {
				if (time_to_first_secondary_pen_days < 0.0) {
					time_to_first_secondary_pen_days <- float(cur_min) / 1440.0;
				}
				if (src = "wall") {
					src_pens_wall <- src_pens_wall + 1;
				} else if (src = "farmer") {
					src_pens_farmer <- src_pens_farmer + 1;
				} else if (src = "env") {
					src_pens_env <- src_pens_env + 1;
				}
			}
		}

		if (enable_csv_export and csv_headers_written) {
			string ev_line <- scenario_name + "," + run_seed + "," + cur_min + "," + cur_day + ","
				+ victim.id + "," + pen_obj.pen_id + "," + src + "," + src_pen + ","
				+ (first_in_pen ? 1 : 0) + "," + inf_id + "," + gen + "\n";
			save ev_line to: events_csv_path format: "text" rewrite: false;
		}
	}

	// ==================== GUI PIG BEHAVIOR LOOP (SINGLE GLOBAL DISPATCH) ====================
	reflex step_pig_behaviors when: farm_initialized and enable_pig_movement_sim and (sim_step_minutes = 1) {
		int cur_min <- sim_minutes;
		ask FarmPig {
			if (seir != 4) {
				current_sim_minutes <- cur_min;
				do normal_routine;
			}
		}
	}

	// ==================== CORE EPIDEMIOLOGICAL ENGINE (EXACT DELTA_T INVARIANT) ====================
	/**
	 * Executes every epi_step_minutes simulated minutes (delta_t = epi_step_minutes / 1440 days):
	 *   Step A: Snapshot current pen infectious fractions (I + alpha_D * D_unremoved) / N_eff
	 *   Step B: Update pen environmental reservoir (exponential decay + shedding)
	 *   Step C: Competing-risks transmission across direct + wall + env pathways (zero order bias)
	 *   Step D: Advance SEIR-D timers & transitions (E->I, I->D/R, R->S after 365d, carcass removal)
	 *   Step E: Natural between-shift decay of Farmer fomite load
	 *   Step F: Refresh pen & farm KPI snapshots
	 */
	reflex epidemiological_step when: farm_initialized and sim_minutes > 0 and (sim_minutes mod epi_step_minutes = 0) {
		float dt_days <- float(epi_step_minutes) / 1440.0;
		int cur_day <- int(sim_minutes / 1440);
		int n_pens <- length(PigPen);

		// --- STEP A: Snapshot pen infectious pressure BEFORE updating states ---
		ask PigPen {
			do refresh_stats;
		}

		// --- STEP B: Update environmental viral reservoir (exact exponential integration) ---
		if (enable_env_pathway) {
			ask PigPen {
				if (env_load > 0.0) {
					env_load <- env_load * exp(-env_decay_rate * dt_days);
				}
				if (infectious_prev > 0.0) {
					env_load <- 1.0 - (1.0 - env_load) * exp(-env_shed_rate * infectious_prev * dt_days);
					last_env_source_pen_id <- pen_id;
				}
				if (env_load < 1e-5) {
					env_load <- 0.0;
				} else if (env_load > 1.0) {
					env_load <- 1.0;
				}
			}
		}

		// --- STEP C: Competing-risks exposures (Direct + Adjacent Slatted Wall + Env) ---
		loop i from: 0 to: n_pens - 1 {
			PigPen p <- PigPen[i];
			if (p.susceptible_count <= 0) {
				// No susceptible pigs in this pen
			} else {
				// 1. Within-pen direct hazard (frequency-dependent)
				float h_direct <- (enable_direct_pathway and p.infectious_prev > 0.0)
					? (beta_within * p.infectious_prev) : 0.0;

				// 2. Adjacent same-row slatted iron-bar wall hazards
				float h_wall_left <- 0.0;
				float h_wall_right <- 0.0;
				bool wall_open <- enable_wall_pathway and !(isolate_blocks_wall and p.is_isolated);
				if (wall_open) {
					int my_row <- int(i / PENS_PER_ROW);
					if (i > 0 and int((i - 1) / PENS_PER_ROW) = my_row) {
						PigPen p_left <- PigPen[i - 1];
						if (!(isolate_blocks_wall and p_left.is_isolated) and p_left.infectious_prev > 0.0) {
							h_wall_left <- beta_between * p_left.infectious_prev;
						}
					}
					if (i < n_pens - 1 and int((i + 1) / PENS_PER_ROW) = my_row) {
						PigPen p_right <- PigPen[i + 1];
						if (!(isolate_blocks_wall and p_right.is_isolated) and p_right.infectious_prev > 0.0) {
							h_wall_right <- beta_between * p_right.infectious_prev;
						}
					}
				}
				float h_wall <- h_wall_left + h_wall_right;

				// 3. Environmental / trough reservoir hazard
				float h_env <- (enable_env_pathway and p.env_load > 0.0)
					? (beta_env * p.env_load) : 0.0;

				float h_total <- h_direct + h_wall + h_env;
				if (h_total > 0.0) {
					float prob_inf <- 1.0 - exp(-h_total * dt_days);
					list<FarmPig> inf_candidates <- [];
					if (h_direct > 0.0) {
						inf_candidates <- p.my_pigs where (each.seir = 2 or (each.seir = 4 and !each.carcass_removed and carcass_infectivity_weight > 0.0));
					}

					loop pg over: p.my_pigs {
						if (pg.seir = 0 and flip(prob_inf)) {
							float draw_src <- rnd(0.0, h_total);
							string src <- "direct";
							int src_pen <- p.pen_id;
							int inf_id <- -1;
							int gen <- -1;

							if (draw_src < h_direct) {
								src <- "direct";
								src_pen <- p.pen_id;
								if (!empty(inf_candidates)) {
									FarmPig chosen <- one_of(inf_candidates);
									inf_id <- chosen.id;
									gen <- (chosen.generation >= 0) ? (chosen.generation + 1) : -1;
								}
							} else if (draw_src < h_direct + h_wall_left) {
								src <- "wall";
								src_pen <- p.pen_id - 1;
							} else if (draw_src < h_direct + h_wall) {
								src <- "wall";
								src_pen <- p.pen_id + 1;
							} else {
								src <- "env";
								src_pen <- (p.last_env_source_pen_id > 0) ? p.last_env_source_pen_id : p.pen_id;
							}
							do expose_pig_causal(pg, p, src, src_pen, inf_id, gen);
						}
					}
				}
			}
		}

		// --- STEP D: Disease Progression (E->I, I->D/R, R->S after 365d, Carcass Removal) ---
		int inf_k <- exponential_waiting_times ? 1 : infectious_shape_k;
		float step_min <- float(epi_step_minutes);

		ask FarmPig {
			if (just_exposed) {
				just_exposed <- false;
			} else if (seir = 1) {
				expose_time <- expose_time + step_min;
				if (expose_time >= target_expose_minutes) {
					seir <- 2;
					expose_time <- 0.0;
					infect_time <- 0.0;
					target_infect_minutes <- myself.sample_erlang_minutes(mean_infectious_days, inf_k);
				}
			} else if (seir = 2) {
				infect_time <- infect_time + step_min;
				if (infect_time >= target_infect_minutes) {
					infect_time <- 0.0;
					if (flip(case_fatality_rate)) {
						// Virulent ASF mortality
						seir <- 4;
						current <- 9;
						do release_trough;
						carcass_age_minutes <- 0.0;
						carcass_removed <- (carcass_removal_hours <= 0.0);
					} else {
						// Recovery with 1-year (365-day) immunity per veterinary experts
						seir <- 3;
						shed_time <- 0.0;
						immunity_duration_minutes <- immunity_days * 1440.0;
						recover_count <- recover_count + 1;
					}
				}
			} else if (seir = 3) {
				shed_time <- shed_time + step_min;
				if (shed_time >= immunity_duration_minutes) {
					seir <- 0;
					shed_time <- 0.0;
				}
			} else if (seir = 4 and !carcass_removed) {
				carcass_age_minutes <- carcass_age_minutes + step_min;
				if (carcass_age_minutes >= carcass_removal_hours * 60.0) {
					carcass_removed <- true;
				}
			}
		}

		// --- STEP E: Natural between-shift decay of Farmer fomite load ---
		if (fomite_decay_per_day > 0.0 and !empty(Farmer)) {
			float f_decay_mult <- exp(-fomite_decay_per_day * dt_days);
			ask Farmer {
				if (fomite_load > 0.0) {
					fomite_load <- fomite_load * f_decay_mult;
					if (fomite_load < 0.001) {
						fomite_load <- 0.0;
					}
					has_pathogen <- (fomite_load >= 0.01);
				}
			}
		}

		// --- STEP F: Refresh pen & farm epidemiological trackers ---
		int tot_e <- 0;
		int tot_i <- 0;
		ask PigPen {
			do refresh_stats;
			tot_e <- tot_e + exposed_count;
			tot_i <- tot_i + infected_count;
		}
		if (tot_i > peak_I_count) {
			peak_I_count <- tot_i;
			peak_day <- cur_day;
		}
		if (tot_e + tot_i > 0) {
			last_active_day <- cur_day;
		}
	}

	// ==================== DAILY PLF-DFI / MORTALITY DETECTION & CSV LOGGING ====================
	reflex daily_surveillance_and_log when: farm_initialized and sim_minutes > 0 and (sim_minutes mod 1440 = 0) {
		int cur_min <- sim_minutes;
		int cur_day <- int(cur_min / 1440);

		// First ensure pigs have refreshed daily DFI/weight before checking PLF triggers
		ask FarmPig {
			do refresh_per_day(cur_min);
		}
		ask PigPen {
			do refresh_stats;
		}

		// --- PLF-DFI vs Mortality Early Detection & Pen Isolation Controller (EXP-05) ---
		if (detection_mode != "none") {
			ask PigPen {
				// Step 1: Check detection trigger if not yet detected
				if (detected_day < 0) {
					bool triggered <- false;
					if (detection_mode = "mortality") {
						triggered <- (dead_count >= mortality_detect_threshold);
					} else if (detection_mode = "plf_dfi") {
						// Trigger on pen daily DFI drop >= threshold OR visible mortality
						triggered <- (dfi_drop_ratio >= plf_dfi_drop_threshold) or (dead_count >= mortality_detect_threshold);
					}
					if (triggered) {
						detected_day <- cur_day;
						if (myself.first_detection_day < 0) {
							myself.first_detection_day <- cur_day;
						}
					}
				}
				// Step 2: Enforce pen isolation once response delay has elapsed
				if (!is_isolated and detected_day >= 0 and (cur_day - detected_day) >= detection_response_delay_days) {
					is_isolated <- true;
					isolated_day <- cur_day;
					pen_type <- "ISOLATED";
				}
			}
		}

		// --- Daily CSV export ---
		if (enable_csv_export and csv_headers_written) {
			do log_daily_csv(cur_day);
		}

		// --- End of simulation horizon ---
		if (cur_day >= SIM_DAYS) {
			if (enable_csv_export and !summary_written) {
				do write_summary_csv;
			}
			if (!headless_mode) {
				do pause;
			}
		}
	}

	// ==================== CSV EXPORT HELPERS ====================
	action init_csv_files {
		string base_prefix <- output_dir + "/" + scenario_name + "_seed" + run_seed;
		daily_csv_path <- base_prefix + "_daily.csv";
		events_csv_path <- base_prefix + "_events.csv";
		summary_csv_path <- base_prefix + "_summary.csv";

		string daily_header <- "scenario,seed,day,cycle,num_pens,pens_per_row,total_pigs,S,E,I,R,D,"
			+ "ever_infected_pigs,infected_pens_active,ever_infected_pens,isolated_pens,"
			+ "avg_weight_alive,farm_daily_dfi,farm_target_dfi,cum_direct,cum_wall,cum_farmer,cum_env,"
			+ "farmer_carriers,max_fomite_load,farmer_total_visits,farmer_inter_pen_moves,"
			+ "farmer_disinf_done,farmer_disinf_opp,farmer_contam_visits_clean,farmer_infecting_visits_clean\n";
		save daily_header to: daily_csv_path format: "text" rewrite: true;

		string ev_header <- "scenario,seed,cycle,day,pig_id,pen_id,source,source_pen_id,is_first_in_pen,infector_id,generation\n";
		save ev_header to: events_csv_path format: "text" rewrite: true;

		csv_headers_written <- true;
	}

	action log_daily_csv (int cur_day) {
		int cnt_s <- int(PigPen sum_of (each.susceptible_count));
		int cnt_e <- int(PigPen sum_of (each.exposed_count));
		int cnt_i <- int(PigPen sum_of (each.infected_count));
		int cnt_r <- int(PigPen sum_of (each.recovered_count));
		int cnt_d <- int(PigPen sum_of (each.dead_count));
		int cnt_ever_pigs <- FarmPig count (each.ever_infected);
		int active_pens <- PigPen count (each.exposed_count > 0 or each.infected_count > 0);
		int ever_pens <- PigPen count (each.ever_infected);
		int iso_pens <- PigPen count (each.is_isolated);

		int alive_tot <- cnt_s + cnt_e + cnt_i + cnt_r;
		float w_tot <- float(PigPen sum_of (each.total_weight_alive));
		float avg_w <- (alive_tot > 0) ? (w_tot / float(alive_tot)) : 0.0;
		float f_dfi <- float(PigPen sum_of (each.pen_daily_dfi));
		float f_tdfi <- float(PigPen sum_of (each.pen_expected_dfi));

		int f_carriers <- Farmer count (each.has_pathogen);
		float max_vf <- empty(Farmer) ? 0.0 : float(Farmer max_of (each.fomite_load));
		int f_visits <- empty(Farmer) ? 0 : int(Farmer sum_of (each.total_visits));
		int f_moves <- empty(Farmer) ? 0 : int(Farmer sum_of (each.inter_pen_moves));
		int f_ddone <- empty(Farmer) ? 0 : int(Farmer sum_of (each.disinf_done));
		int f_dopp <- empty(Farmer) ? 0 : int(Farmer sum_of (each.disinf_opportunities));
		int f_cvc <- empty(Farmer) ? 0 : int(Farmer sum_of (each.contaminated_visits_to_clean));
		int f_ivc <- empty(Farmer) ? 0 : int(Farmer sum_of (each.infecting_visits_to_clean));

		string row_line <- scenario_name + "," + run_seed + "," + cur_day + "," + sim_minutes + ","
			+ NUM_PENS + "," + PENS_PER_ROW + "," + total_pigs_initial + ","
			+ cnt_s + "," + cnt_e + "," + cnt_i + "," + cnt_r + "," + cnt_d + ","
			+ cnt_ever_pigs + "," + active_pens + "," + ever_pens + "," + iso_pens + ","
			+ (avg_w with_precision 3) + "," + (f_dfi with_precision 3) + "," + (f_tdfi with_precision 3) + ","
			+ cum_inf_direct + "," + cum_inf_wall + "," + cum_inf_farmer + "," + cum_inf_env + ","
			+ f_carriers + "," + (max_vf with_precision 4) + "," + f_visits + "," + f_moves + ","
			+ f_ddone + "," + f_dopp + "," + f_cvc + "," + f_ivc + "\n";
		save row_line to: daily_csv_path format: "text" rewrite: false;
	}

	action write_summary_csv {
		int cnt_s <- int(PigPen sum_of (each.susceptible_count));
		int cnt_e <- int(PigPen sum_of (each.exposed_count));
		int cnt_i <- int(PigPen sum_of (each.infected_count));
		int cnt_r <- int(PigPen sum_of (each.recovered_count));
		int cnt_d <- int(PigPen sum_of (each.dead_count));
		int cnt_ever_pigs <- FarmPig count (each.ever_infected);
		int ever_pens <- PigPen count (each.ever_infected);
		int iso_pens <- PigPen count (each.is_isolated);

		float far_pct <- (total_pigs_initial > 0) ? (100.0 * float(cnt_ever_pigs) / float(total_pigs_initial)) : 0.0;
		float inf_pens_pct <- (NUM_PENS > 0) ? (100.0 * float(ever_pens) / float(NUM_PENS)) : 0.0;
		int init_pen_cnt <- max(1, length(initial_infected_pens));
		int outbreak_spread <- (ever_pens > init_pen_cnt) ? 1 : 0;
		float peak_prev_pct <- (total_pigs_initial > 0) ? (100.0 * float(peak_I_count) / float(total_pigs_initial)) : 0.0;

		int secondary_pens <- max(0, ever_pens - init_pen_cnt);
		float hmir_pct <- (secondary_pens > 0) ? (100.0 * float(src_pens_farmer) / float(secondary_pens)) : 0.0;

		int f_visits <- empty(Farmer) ? 0 : int(Farmer sum_of (each.total_visits));
		int f_moves <- empty(Farmer) ? 0 : int(Farmer sum_of (each.inter_pen_moves));
		int f_ddone <- empty(Farmer) ? 0 : int(Farmer sum_of (each.disinf_done));
		int f_dopp <- empty(Farmer) ? 0 : int(Farmer sum_of (each.disinf_opportunities));
		int f_cvc <- empty(Farmer) ? 0 : int(Farmer sum_of (each.contaminated_visits_to_clean));
		int f_ivc <- empty(Farmer) ? 0 : int(Farmer sum_of (each.infecting_visits_to_clean));

		float realized_c <- (f_dopp > 0) ? (100.0 * float(f_ddone) / float(f_dopp)) : 0.0;
		float trv_val <- (f_cvc > 0) ? (float(f_ivc) / float(f_cvc)) : 0.0;

		string hdr <- "scenario,seed,num_pens,pens_per_row,sim_days,epi_step_minutes,"
			+ "beta_within,beta_between,beta_env,mean_latent_days,mean_infectious_days,case_fatality_rate,"
			+ "p_pickup,p_drop,fomite_decay_per_visit,visits_per_day,biosecurity_compliance,disinfection_efficacy,"
			+ "env_decay_rate,farmer_movement_policy,detection_mode,total_pigs,"
			+ "final_S,final_E,final_I,final_R,final_D,ever_infected_pigs,final_attack_rate_pct,"
			+ "ever_infected_pens,infected_pens_pct,outbreak_spread,peak_I_count,peak_prevalence_pct,peak_day,"
			+ "epidemic_duration_days,time_to_first_secondary_pen_days,first_detection_day,isolated_pens_count,"
			+ "gen1_secondary_from_index,src_pigs_direct,src_pigs_wall,src_pigs_farmer,src_pigs_env,"
			+ "src_pens_wall,src_pens_farmer,src_pens_env,hmir_pct,cross_pen_events,"
			+ "farmer_total_visits,farmer_inter_pen_moves,realized_disinf_compliance_pct,trv_prob,"
			+ "initial_infected_pens,initial_infected_pens_count\n";

		string row_val <- scenario_name + "," + run_seed + "," + NUM_PENS + "," + PENS_PER_ROW + "," + SIM_DAYS + "," + epi_step_minutes + ","
			+ (beta_within with_precision 4) + "," + (beta_between with_precision 4) + "," + (beta_env with_precision 4) + ","
			+ (mean_latent_days with_precision 3) + "," + (mean_infectious_days with_precision 3) + "," + (case_fatality_rate with_precision 4) + ","
			+ (p_pickup with_precision 4) + "," + (p_drop with_precision 4) + "," + (fomite_decay_per_visit with_precision 4) + ","
			+ (visits_per_day with_precision 3) + "," + (biosecurity_compliance with_precision 4) + "," + (disinfection_efficacy with_precision 4) + ","
			+ (env_decay_rate with_precision 4) + "," + farmer_movement_policy + "," + detection_mode + "," + total_pigs_initial + ","
			+ cnt_s + "," + cnt_e + "," + cnt_i + "," + cnt_r + "," + cnt_d + "," + cnt_ever_pigs + "," + (far_pct with_precision 3) + ","
			+ ever_pens + "," + (inf_pens_pct with_precision 3) + "," + outbreak_spread + "," + peak_I_count + "," + (peak_prev_pct with_precision 3) + "," + peak_day + ","
			+ last_active_day + "," + (time_to_first_secondary_pen_days with_precision 3) + "," + first_detection_day + "," + iso_pens + ","
			+ gen1_secondary_from_index + "," + cum_inf_direct + "," + cum_inf_wall + "," + cum_inf_farmer + "," + cum_inf_env + ","
			+ src_pens_wall + "," + src_pens_farmer + "," + src_pens_env + "," + (hmir_pct with_precision 3) + "," + cross_pen_events + ","
			+ f_visits + "," + f_moves + "," + (realized_c with_precision 3) + "," + (trv_val with_precision 4) + ","
			+ initial_infected_pens_label + "," + init_pen_cnt + "\n";

		save hdr to: summary_csv_path format: "text" rewrite: true;
		save row_val to: summary_csv_path format: "text" rewrite: false;
		summary_written <- true;
	}

	// ==================== CHART DATA HELPERS ====================
	list<string> get_pen_labels {
		if (empty(PigPen)) { return ["Pen 1"]; }
		return PigPen collect ("Pen " + each.pen_id);
	}

	list<float> get_pen_avg_weights {
		if (empty(PigPen)) { return [22.5]; }
		return PigPen collect ((each.alive_count > 0) ? (each.total_weight_alive / float(each.alive_count)) : 0.0);
	}

	PigPen get_active_pen {
		if (selected_pen != nil and !dead(selected_pen)) {
			return PigPen(selected_pen);
		}
		if (!empty(PigPen)) {
			return PigPen[0];
		}
		return nil;
	}

	list<string> get_selected_pen_pig_labels {
		PigPen p <- get_active_pen();
		if (p = nil or empty(p.my_pigs)) { return ["Pig 1"]; }
		return p.my_pigs collect ("Pig " + ((each.id mod PIGS_PER_PEN) + 1));
	}

	list<float> get_selected_pen_pig_cfis {
		PigPen p <- get_active_pen();
		if (p = nil or empty(p.my_pigs)) { return [0.0]; }
		return p.my_pigs collect (each.cfi);
	}

	list<float> get_selected_pen_pig_weights {
		PigPen p <- get_active_pen();
		if (p = nil or empty(p.my_pigs)) { return [22.5]; }
		return p.my_pigs collect (each.weight);
	}

	// ==================== CAMERA UNLOCK ====================
	reflex reset_camera_dynamic when: farm_initialized and !headless_mode and (first_load_frame or overview_cam_dynamic or detail_cam_dynamic) {
		first_load_frame <- false;
		if (overview_cam_dynamic) {
			overview_cam_dynamic <- false;
		}
		if (detail_cam_dynamic) {
			detail_cam_dynamic <- false;
		}
	}
}


// =====================================================================
//                     PIGPEN SPECIES (MACRO AGENT)
// =====================================================================
species PigPen {
	int pen_id <- 1;
	int zone_id <- 1;
	point pen_origin <- {0, 0};
	string pen_type <- "Normal";
	bool is_index_pen <- false;

	list<FarmPig> my_pigs <- [];
	list<PenTrough> my_troughs <- [];

	// Environmental reservoir & biosecurity isolation state
	float env_load <- 0.0;
	int last_env_source_pen_id <- -1;
	bool is_isolated <- false;
	int detected_day <- -1;
	int isolated_day <- -1;

	// Causal invasion tracking
	bool ever_infected <- false;
	int first_infected_cycle <- -1;
	string first_infection_source <- "none";

	// Single-pass aggregated SEIR-D & PLF stats
	float total_weight_alive <- 0.0;
	int susceptible_count <- 0;
	int exposed_count <- 0;
	int infected_count <- 0;
	int recovered_count <- 0;
	int dead_count <- 0;
	int alive_count <- 0;
	int unremoved_carcass_count <- 0;
	float infectious_prev <- 0.0;

	float pen_daily_dfi <- 0.0;
	float pen_expected_dfi <- 0.0;
	float dfi_drop_ratio <- 0.0;

	action refresh_stats {
		float w_sum <- 0.0;
		float dfi_sum <- 0.0;
		float tdfi_sum <- 0.0;
		int s_cnt <- 0;
		int e_cnt <- 0;
		int i_cnt <- 0;
		int r_cnt <- 0;
		int d_cnt <- 0;
		int unrem_cnt <- 0;

		loop p over: my_pigs {
			tdfi_sum <- tdfi_sum + p.target_dfi;
			if (p.seir = 0) {
				s_cnt <- s_cnt + 1;
				w_sum <- w_sum + p.weight;
				dfi_sum <- dfi_sum + p.dfi;
			} else if (p.seir = 1) {
				e_cnt <- e_cnt + 1;
				w_sum <- w_sum + p.weight;
				dfi_sum <- dfi_sum + p.dfi;
			} else if (p.seir = 2) {
				i_cnt <- i_cnt + 1;
				w_sum <- w_sum + p.weight;
				dfi_sum <- dfi_sum + p.dfi;
			} else if (p.seir = 3) {
				r_cnt <- r_cnt + 1;
				w_sum <- w_sum + p.weight;
				dfi_sum <- dfi_sum + p.dfi;
			} else if (p.seir = 4) {
				d_cnt <- d_cnt + 1;
				if (!p.carcass_removed) {
					unrem_cnt <- unrem_cnt + 1;
				}
			}
		}

		total_weight_alive <- w_sum;
		susceptible_count <- s_cnt;
		exposed_count <- e_cnt;
		infected_count <- i_cnt;
		recovered_count <- r_cnt;
		dead_count <- d_cnt;
		alive_count <- s_cnt + e_cnt + i_cnt + r_cnt;
		unremoved_carcass_count <- unrem_cnt;

		float eff_inf <- float(i_cnt) + carcass_infectivity_weight * float(unrem_cnt);
		float eff_denom <- max(1.0, float(alive_count) + ((carcass_infectivity_weight > 0.0) ? float(unrem_cnt) : 0.0));
		infectious_prev <- min(1.0, eff_inf / eff_denom);

		pen_daily_dfi <- dfi_sum;
		pen_expected_dfi <- max(0.01, tdfi_sum);
		dfi_drop_ratio <- max(0.0, 1.0 - (pen_daily_dfi / pen_expected_dfi));
	}

	aspect macro {
		draw pen_bg_img size: {PEN_WIDTH, PEN_HEIGHT};

		// Subtle severity tint overlay
		if (is_isolated) {
			draw rectangle(PEN_WIDTH, PEN_HEIGHT) color: rgb(60, 130, 220, 45) border: rgb(80, 190, 255) width: 3;
		} else if (infected_count > 0 or dead_count > 0) {
			draw rectangle(PEN_WIDTH, PEN_HEIGHT) color: rgb(220, 45, 45, 45) border: rgb(235, 65, 55) width: 2;
		} else if (exposed_count > 0) {
			draw rectangle(PEN_WIDTH, PEN_HEIGHT) color: rgb(245, 165, 45, 40) border: rgb(245, 175, 55) width: 2;
		}

		// Golden selection highlight
		if (self = selected_pen) {
			draw rectangle(PEN_WIDTH + 4.0, PEN_HEIGHT + 4.0)
				 color: rgb(0, 0, 0, 0) border: rgb(255, 205, 50) width: 3;
		}

		// Pen label + Zone tag
		rgb label_color <- is_isolated ? rgb(110, 215, 255) : (is_index_pen ? rgb(255, 180, 80) : rgb(230, 235, 220));
		draw "Pen " + pen_id + " (Z" + zone_id + ")"
			 at: {location.x, pen_origin.y + PEN_HEIGHT + 7.0}
			 color: label_color font: font("Arial", 9, #bold) anchor: #center;

		rgb type_color <- is_isolated ? rgb(100, 200, 255) : ((infected_count > 0) ? rgb(255, 110, 95) : rgb(155, 170, 150));
		draw "[" + pen_type + "]"
			 at: {location.x, pen_origin.y + PEN_HEIGHT + 17.0}
			 color: type_color font: font("Arial", 7, #plain) anchor: #center;

		rgb stat_color <- (exposed_count + infected_count + dead_count > 0) ? rgb(255, 145, 95) : rgb(135, 155, 130);
		draw "E:" + exposed_count + " I:" + infected_count + " R:" + recovered_count + " D:" + dead_count
			 at: {location.x, pen_origin.y + PEN_HEIGHT + 27.0}
			 color: stat_color font: font("Arial", 7, #plain) anchor: #center;
	}
}


// =====================================================================
//                     FARMPIG SPECIES (UNIFIED PIG)
// =====================================================================
species FarmPig parent: ASFPigBase {
	int pen_id <- 1;
	PigPen my_pen <- nil;
	point pen_offset <- {0, 0};

	// ==================== LOCATION OVERRIDES ====================
	point get_relax_loc {
		return pen_offset + {rnd(60.0, 95.0), rnd(60.0, 95.0)};
	}

	point get_gate_in_loc {
		return pen_offset + {rnd(40.0, 48.0), rnd(48.0, 56.0)};
	}

	point get_gate_out_loc {
		return pen_offset + {95.0, 48.0};
	}

	point get_drink_loc {
		return pen_offset + water_locs[rnd(length(water_locs) - 1)];
	}

	point get_excrete_loc {
		return pen_offset + {rnd(10.0, 40.0), rnd(60.0, 95.0)};
	}

	// ==================== TROUGH INTERACTION (CACHED PER PEN) ====================
	action eat {
		if (my_pen != nil) {
			ask my_pen.my_troughs {
				if (add_pig(myself)) {
					myself.location <- location;
					myself.current <- 3;
					myself.duration <- myself.eat_time();
					myself.eat_count <- myself.eat_count + 1;
					break;
				}
			}
		}
	}

	action release_trough {
		if (my_pen != nil) {
			ask my_pen.my_troughs {
				do remove_pig(myself);
			}
		}
	}

	action go_out {
		do release_trough;
		location <- get_gate_out_loc();
		current <- 4;
	}

	// ==================== ASPECTS ====================
	aspect macro {
		if (seir = 0) { draw pig_img size: 5.0; }
		else if (seir = 1) { draw pig_yellow_img size: 5.0; }
		else if (seir = 2) { draw pig_red_img size: 5.0; }
		else if (seir = 3) { draw pig_green_img size: 5.0; }
		else if (seir = 4 and !carcass_removed) {
			draw circle(2.0) color: rgb(95, 95, 105) border: rgb(40, 40, 45);
		}
	}

	aspect detail {
		if (selected_pen != nil and pen_id = PigPen(selected_pen).pen_id) {
			if (seir = 0) { draw pig_img size: 5.0; }
			else if (seir = 1) { draw pig_yellow_img size: 5.0; }
			else if (seir = 2) { draw pig_red_img size: 5.0; }
			else if (seir = 3) { draw pig_green_img size: 5.0; }
			else if (seir = 4 and !carcass_removed) {
				draw circle(2.4) color: rgb(85, 85, 95) border: rgb(220, 70, 70) width: 1;
			}
			if (seir != 4 or !carcass_removed) {
				rgb id_color <- (seir = 2 or seir = 4) ? rgb(255, 255, 255) : rgb(20, 20, 20);
				draw string(id) at: location color: id_color font: font("Arial", 3, #plain) anchor: #center;
			}
		}
	}
}


// =====================================================================
//               MECHANISTIC FARMER SPECIES (HUMAN FOMITE VECTOR)
// =====================================================================
species Farmer {
	int farmer_id <- 1;
	int zone_id <- 0;               // 0 = full farm, >=1 = dedicated biosecurity zone
	list<int> assigned_pens <- [];  // 0-indexed pen IDs managed by this worker

	// Shift & perimeter-corridor navigation state
	string state <- "idle";         // "idle" (at biosecurity rest station), "moving", "visiting", "returning"
	list<int> shift_queue <- [];
	int queue_pos <- 0;
	list<point> nav_waypoints <- []; // Explicit Manhattan perimeter waypoints (NEVER crosses pen interiors!)
	int nav_idx <- 0;
	int current_pen_idx <- -1;
	int last_visited_pen_id <- -1;
	int last_visited_row <- -1;
	int visit_timer <- 0;
	float move_speed <- 45.0;       // Smooth corridor walking speed in GUI (~4.5 m/min)
	point home_loc <- {0, 0};
	point target_loc <- {0, 0};

	// Continuous Fomite Load & Biosecurity Telemetry
	float fomite_load <- 0.0;       // Continuous viral load Vf in [0, 1]
	bool has_pathogen <- false;     // UI flag: fomite_load >= 0.01
	int last_contaminated_pen_id <- -1;

	int total_visits <- 0;
	int inter_pen_moves <- 0;
	int disinf_opportunities <- 0;
	int disinf_done <- 0;
	int contaminated_visits_to_clean <- 0;
	int infecting_visits_to_clean <- 0;

	/**
	 * Starts a shift with the provided ordered pen queue.
	 * In headless/coarse-step mode: executes atomically with exact epidemiological math.
	 * In GUI 1-minute mode: navigates along outer perimeter corridors only (never entering pens).
	 */
	action start_shift_with_queue (list<int> ordered_pens) {
		if (empty(ordered_pens)) {
			return;
		}
		shift_queue <- ordered_pens;

		if (headless_mode or sim_step_minutes > 1) {
			loop p_idx over: shift_queue {
				current_pen_idx <- p_idx;
				location <- world.pen_aisle_point(current_pen_idx);
				do interact_with_pen;
				do leave_pen_and_disinfect;
			}
			if (farmer_movement_policy = "biosecurity_ordered") {
				fomite_load <- fomite_load * (1.0 - disinfection_efficacy);
				if (fomite_load < 0.001) { fomite_load <- 0.0; }
				has_pathogen <- (fomite_load >= 0.01);
			}
			location <- home_loc;
			current_pen_idx <- -1;
			state <- "idle";
			return;
		}

		// GUI smooth corridor navigation
		queue_pos <- 0;
		current_pen_idx <- shift_queue[0];
		point dest_pt <- world.pen_aisle_point(current_pen_idx);
		nav_waypoints <- world.build_corridor_route(location, dest_pt);
		nav_idx <- 0;
		target_loc <- nav_waypoints[0];
		state <- "moving";
	}

	reflex patrol when: farm_initialized and farmer_movement_policy != "none" and !headless_mode and (sim_step_minutes = 1) {
		if (state = "moving" or state = "returning") {
			float dist <- distance_to(location, target_loc);
			if (dist <= move_speed or dist = 0.0) {
				location <- target_loc;
				nav_idx <- nav_idx + 1;
				if (nav_idx < length(nav_waypoints)) {
					target_loc <- nav_waypoints[nav_idx];
				} else if (state = "moving") {
					state <- "visiting";
					visit_timer <- max(1, visit_duration_min);
					do interact_with_pen;
				} else {
					// Arrived cleanly back at Biosecurity Rest Station
					current_pen_idx <- -1;
					state <- "idle";
				}
			} else {
				location <- location + {(target_loc.x - location.x) * (move_speed / dist),
				                        (target_loc.y - location.y) * (move_speed / dist)};
			}
		} else if (state = "visiting") {
			visit_timer <- visit_timer - 1;
			if (visit_timer <= 0) {
				do leave_pen_and_disinfect;
				queue_pos <- queue_pos + 1;
				if (queue_pos < length(shift_queue)) {
					current_pen_idx <- shift_queue[queue_pos];
					point dest_pt <- world.pen_aisle_point(current_pen_idx);
					nav_waypoints <- world.build_corridor_route(location, dest_pt);
					nav_idx <- 0;
					target_loc <- nav_waypoints[0];
					state <- "moving";
				} else {
					if (farmer_movement_policy = "biosecurity_ordered") {
						fomite_load <- fomite_load * (1.0 - disinfection_efficacy);
						if (fomite_load < 0.001) { fomite_load <- 0.0; }
						has_pathogen <- (fomite_load >= 0.01);
					}
					// Walk back along outer perimeter corridor to Biosecurity Rest Station
					nav_waypoints <- world.build_corridor_route(location, home_loc);
					nav_idx <- 0;
					target_loc <- nav_waypoints[0];
					state <- "returning";
				}
			}
		}
	}

	/**
	 * Mechanistic interaction upon entering current_pen_idx:
	 *   1. Deposit / transmit pathogen if carrying fomite_load > 0 (only when enable_human_pathway = true)
	 *   2. Pick up pathogen from Infectious (seir=2) pigs, unremoved carcasses, and env_load (NEVER from E=1)
	 */
	action interact_with_pen {
		if (current_pen_idx < 0 or current_pen_idx >= length(PigPen)) {
			return;
		}
		PigPen cur_pen <- PigPen[current_pen_idx];
		int cur_row <- int(current_pen_idx / PENS_PER_ROW);

		// If single-farmer zoned mode crosses row boundaries, enforce zone-gate disinfection
		if (farmer_movement_policy = "zoned" and NUM_FARMERS = 1 and last_visited_row >= 0 and cur_row != last_visited_row) {
			fomite_load <- fomite_load * (1.0 - disinfection_efficacy);
			if (fomite_load < 0.001) { fomite_load <- 0.0; }
			has_pathogen <- (fomite_load >= 0.01);
		}
		last_visited_row <- cur_row;

		total_visits <- total_visits + 1;
		if (last_visited_pen_id > 0 and last_visited_pen_id != cur_pen.pen_id) {
			inter_pen_moves <- inter_pen_moves + 1;
		}
		last_visited_pen_id <- cur_pen.pen_id;

		if (!enable_human_pathway or cur_pen.is_isolated) {
			return;
		}

		// --- STEP 1: Deposition / Transmission from Farmer to Pen ---
		if (fomite_load >= 0.001 and p_drop > 0.0) {
			bool pen_was_clean <- (!cur_pen.ever_infected);
			if (pen_was_clean) {
				contaminated_visits_to_clean <- contaminated_visits_to_clean + 1;
			}

			int n_alive <- max(1, cur_pen.alive_count);
			// Pen-level scale-invariant fomite hazard: P(>=1 pig infected in clean pen) = 1 - exp(-p_drop * Vf)
			float pig_drop_prob <- 1.0 - exp(-(p_drop * fomite_load) / float(n_alive));
			int infected_this_visit <- 0;
			int src_pen_num <- (last_contaminated_pen_id > 0) ? last_contaminated_pen_id : cur_pen.pen_id;

			loop pg over: cur_pen.my_pigs {
				if (pg.seir = 0 and flip(pig_drop_prob)) {
					ask world {
						do expose_pig_causal(pg, cur_pen, "farmer", src_pen_num, -1, -1);
					}
					infected_this_visit <- infected_this_visit + 1;
				}
			}

			// Optional deposition into pen troughs / environmental reservoir
			if (enable_env_pathway and farmer_env_deposit_factor > 0.0) {
				float deposit <- farmer_env_deposit_factor * p_drop * fomite_load;
				if (deposit > 0.0) {
					cur_pen.env_load <- min(1.0, cur_pen.env_load + deposit);
					if (cur_pen.last_env_source_pen_id < 0) {
						cur_pen.last_env_source_pen_id <- src_pen_num;
					}
				}
			}

			if (pen_was_clean and infected_this_visit > 0) {
				infecting_visits_to_clean <- infecting_visits_to_clean + 1;
			}
		}

		// --- STEP 2: Fomite Pickup from Pen (ONLY Infectious I=2, unremoved carcasses, & env_load; NEVER E=1) ---
		if (p_pickup > 0.0) {
			float env_contrib <- enable_env_pathway ? (0.35 * cur_pen.env_load) : 0.0;
			float rho_pen <- min(1.0, cur_pen.infectious_prev + env_contrib);
			if (rho_pen > 0.0) {
				float dur_factor <- 1.0 - exp(-fomite_pickup_gamma * float(max(1, visit_duration_min)));
				float added_load <- p_pickup * dur_factor * rho_pen;
				fomite_load <- min(1.0, fomite_load + added_load);
				last_contaminated_pen_id <- cur_pen.pen_id;
			}
		}

		has_pathogen <- (fomite_load >= 0.01);
	}

	/**
	 * Upon exiting a pen: mechanical transfer decay (lambda_f) + biosecurity disinfection check (c_bio, eta_disinf).
	 */
	action leave_pen_and_disinfect {
		if (!enable_human_pathway) {
			return;
		}
		// Mechanical transfer/drying loss after pen exit
		if (fomite_load > 0.0) {
			fomite_load <- fomite_load * max(0.0, 1.0 - fomite_decay_per_visit);
		}
		// Disinfection station opportunity
		disinf_opportunities <- disinf_opportunities + 1;
		if (biosecurity_compliance > 0.0 and flip(biosecurity_compliance)) {
			disinf_done <- disinf_done + 1;
			fomite_load <- fomite_load * max(0.0, 1.0 - disinfection_efficacy);
		}
		if (fomite_load < 0.001) {
			fomite_load <- 0.0;
		}
		has_pathogen <- (fomite_load >= 0.01);
	}

	aspect macro {
		string tag <- (state = "idle") ? " REST" : "";
		if (has_pathogen) {
			draw circle(7.5) color: rgb(255, 60, 60, 100) border: rgb(225, 30, 30) width: 2;
			draw "F" + farmer_id + tag + " Vf:" + (fomite_load with_precision 2)
				 at: {location.x, location.y - 8.5} color: rgb(255, 95, 85) font: font("Arial", 7, #bold) anchor: #center;
		} else if (state = "idle") {
			draw circle(6.0) color: rgb(110, 155, 195, 75) border: rgb(135, 185, 225) width: 1;
			draw "F" + farmer_id + " REST"
				 at: {location.x, location.y - 8.5} color: rgb(165, 210, 245) font: font("Arial", 6, #plain) anchor: #center;
		} else {
			draw circle(6.0) color: rgb(60, 220, 60, 70) border: rgb(40, 180, 40) width: 1;
			draw "F" + farmer_id + " CLEAN"
				 at: {location.x, location.y - 8.5} color: rgb(110, 235, 115) font: font("Arial", 6, #plain) anchor: #center;
		}
		draw farmer_img size: 10.0;
	}

	aspect detail {
		if (selected_pen != nil and state != "idle" and current_pen_idx = (PigPen(selected_pen).pen_id - 1)) {
			if (has_pathogen) {
				draw circle(7.5) color: rgb(255, 60, 60, 100) border: rgb(225, 30, 30) width: 2;
				draw "F" + farmer_id + " Vf:" + (fomite_load with_precision 2)
					 at: {location.x, location.y - 8.5} color: rgb(255, 95, 85) font: font("Arial", 7, #bold) anchor: #center;
			} else {
				draw circle(6.0) color: rgb(60, 220, 60, 70) border: rgb(40, 180, 40) width: 1;
				draw "F" + farmer_id + " CLEAN"
					 at: {location.x, location.y - 8.5} color: rgb(110, 235, 115) font: font("Arial", 6, #plain) anchor: #center;
			}
			draw farmer_img size: 10.0;
		}
	}
}


// =====================================================================
//                   PENTROUGH SPECIES (UNIFIED TROUGH)
// =====================================================================
species PenTrough parent: Trough {
	int pen_id <- 1;
	PigPen my_pen <- nil;

	aspect base {
		bool contaminated <- (my_pen != nil and my_pen.env_load >= 0.05);
		rgb fill_c <- contaminated ? rgb(245, 130, 40) : rgb(55, 115, 215);
		rgb border_c <- contaminated ? rgb(200, 75, 15) : rgb(35, 80, 170);
		draw rectangle(3.0, 8.0) color: fill_c border: border_c;
	}

	aspect detail {
		if (selected_pen != nil and pen_id = PigPen(selected_pen).pen_id) {
			bool contaminated <- (my_pen != nil and my_pen.env_load >= 0.05);
			rgb fill_c <- contaminated ? rgb(245, 130, 40) : rgb(55, 115, 215);
			rgb border_c <- contaminated ? rgb(200, 75, 15) : rgb(35, 80, 170);
			draw rectangle(3.0, 8.0) color: fill_c border: border_c;
		}
	}
}


// =====================================================================
//                 EXPERIMENT 1: INTERACTIVE GUI (TwoLayerFarm)
// =====================================================================
experiment TwoLayerFarm type: gui {

	// ==================== FARM SETUP ====================
	parameter "Number of Pens (1-50)" var: NUM_PENS min: 1 max: 50 init: 20 category: "1. Farm Setup" on_change: {
		ask simulation {
			if (length(initial_infected_pen_str) > 0) {
				bool ok <- validate_initial_infected_pen(false);
			}
		}
	};
	parameter "Pens per Row (1-10)" var: PENS_PER_ROW min: 1 max: 10 init: 5 category: "1. Farm Setup";
	parameter "Simulation Horizon (Days)" var: SIM_DAYS min: 1 max: 120 init: 60 category: "1. Farm Setup";
	parameter "Inspect Pen ID (1-50)" var: selected_pen_id min: 1 max: 50 init: 1 category: "1. Farm Setup" on_change: {
		ask simulation {
			do select_pen_by_id(selected_pen_id);
		}
		do update_outputs;
	};

	// ==================== ASF EPIDEMIOLOGY ====================
	parameter "Initial Infected Pens (e.g. 1 or 1, 10)" var: initial_infected_pen_str init: "1" category: "2. ASF Epidemiology" on_change: {
		ask simulation {
			bool ok <- validate_initial_infected_pen(false);
		}
	};
	parameter "Initial Index Pigs per Outbreak Pen" var: initial_infected_pigs min: 1 max: 20 init: 1 step: 1 category: "2. ASF Epidemiology";
	parameter "Within-Pen Beta (day^-1)" var: beta_within min: 0.0 max: 3.0 init: 1.05 step: 0.01 category: "2. ASF Epidemiology";
	parameter "Slatted-Wall Beta (day^-1)" var: beta_between min: 0.0 max: 2.0 init: 0.46 step: 0.01 category: "2. ASF Epidemiology";
	parameter "Environmental Beta (day^-1)" var: beta_env min: 0.0 max: 1.0 init: 0.12 step: 0.01 category: "2. ASF Epidemiology";
	parameter "Case Fatality Rate (u)" var: case_fatality_rate min: 0.0 max: 1.0 init: 0.95 step: 0.01 category: "2. ASF Epidemiology";
	parameter "Post-Recovery Immunity (Days)" var: immunity_days min: 30.0 max: 730.0 init: 365.0 step: 5.0 category: "2. ASF Epidemiology";
	parameter "Epi Update Step (min)" var: epi_step_minutes among: [15, 1, 60] init: 15 category: "2. ASF Epidemiology";

	// ==================== HUMAN VECTOR & BIOSECURITY ====================
	parameter "Number of Farmers" var: NUM_FARMERS min: 1 max: 10 init: 2 step: 1 category: "3. Human & Biosecurity";
	parameter "Farmer Movement Policy" var: farmer_movement_policy among: ["serpentine", "none", "random", "zoned", "biosecurity_ordered"] init: "serpentine" category: "3. Human & Biosecurity";
	parameter "Care Shifts per Day" var: visits_per_day min: 0.5 max: 4.0 init: 2.0 step: 0.5 category: "3. Human & Biosecurity";
	parameter "Disinfection Compliance (c_bio)" var: biosecurity_compliance min: 0.0 max: 1.0 init: 0.0 step: 0.01 category: "3. Human & Biosecurity";
	parameter "Disinfection Efficacy (eta)" var: disinfection_efficacy min: 0.0 max: 1.0 init: 0.90 step: 0.01 category: "3. Human & Biosecurity";
	parameter "Early Detection Mode" var: detection_mode among: ["none", "mortality", "plf_dfi"] init: "none" category: "3. Human & Biosecurity";
	parameter "PLF DFI Drop Threshold" var: plf_dfi_drop_threshold min: 0.05 max: 0.40 init: 0.15 step: 0.01 category: "3. Human & Biosecurity";

	// ==================== PATHWAY SWITCHES & CSV EXPORT ====================
	parameter "Enable Direct Pathway" var: enable_direct_pathway init: true category: "4. Pathways & Export";
	parameter "Enable Wall Pathway" var: enable_wall_pathway init: true category: "4. Pathways & Export";
	parameter "Enable Human Pathway" var: enable_human_pathway init: true category: "4. Pathways & Export";
	parameter "Enable Env Pathway" var: enable_env_pathway init: true category: "4. Pathways & Export";
	parameter "Enable CSV Export" var: enable_csv_export init: false category: "4. Pathways & Export";
	parameter "Scenario Name" var: scenario_name init: "EXP02_Serpentine" category: "4. Pathways & Export";
	parameter "Run Seed Label" var: run_seed min: 1 max: 10000 init: 1 category: "4. Pathways & Export";

	// ==================== SET CONFIGURATION BUTTON ====================
	user_command "Set Configuration" {
		ask simulation {
			do setup_farm;
		}
		do update_outputs;
	}

	// ==================== MOUSE CLICK HANDLER ====================
	action select_pen_click {
		point loc <- #user_location;
		loop pen over: PigPen {
			point origin <- pen.pen_origin;
			if (loc.x >= origin.x and loc.x <= origin.x + PEN_WIDTH
				and loc.y >= origin.y and loc.y <= origin.y + PEN_HEIGHT) {
				selected_pen <- pen;
				selected_pen_id <- pen.pen_id;
				detail_cam_x <- pen.location.x;
				detail_cam_y <- pen.location.y;
				detail_cam_z <- 130.0;
				detail_cam_dynamic <- true;
				break;
			}
		}
		do update_outputs;
	}

	output {
		layout horizontal([
			vertical([0::5500, 1::4500])::5000,
			vertical([
				horizontal([2::5000, 3::5000])::3400,
				horizontal([4::5000, 5::5000])::3300,
				horizontal([6::5000, 7::5000])::3300
			])::5000
		]) tabs: true;

		// ==================== LAYER 1: FARM OVERVIEW ====================
		display "Farm Overview" type: opengl axes: false antialias: true background: rgb(38, 45, 38) {
			camera #default location: {overview_cam_x, overview_cam_y, overview_cam_z}
				   target: {overview_cam_x, overview_cam_y, 0.0} dynamic: overview_cam_dynamic;

			species PigPen aspect: macro;
			species FarmPig aspect: macro;
			species Farmer aspect: macro;

			// Slatted iron-bar partition walls between adjacent same-row pens
			graphics "partition_walls" {
				int pen_count <- length(PEN_ORIGINS);
				int total_pens <- length(PigPen);
				loop i from: 0 to: pen_count - 2 {
					int row_i <- int(i / PENS_PER_ROW);
					int row_next <- int((i + 1) / PENS_PER_ROW);
					if (row_i = row_next and i + 1 < total_pens) {
						float wall_x <- PEN_ORIGINS[i].x + PEN_WIDTH + PEN_GAP / 2.0;
						float wall_y <- PEN_ORIGINS[i].y;
						PigPen p_left <- PigPen[i];
						PigPen p_right <- PigPen[i + 1];
						bool blocked <- isolate_blocks_wall and (p_left.is_isolated or p_right.is_isolated);
						bool active_risk <- !blocked and (p_left.infected_count > 0 or p_right.infected_count > 0);
						rgb wall_color <- blocked ? rgb(80, 195, 255) : (active_risk ? rgb(230, 65, 50) : rgb(115, 100, 80));
						draw line([{wall_x, wall_y}, {wall_x, wall_y + PEN_HEIGHT}]) color: wall_color width: (blocked ? 3 : 2);
					}
				}
			}

			// Compact responsive top-left HUD overlay (stays clear of Row-1 pens even at 20-50 pens)
			overlay position: {0, 0} size: {0, 0} transparency: 0.08 {
				float env_max <- max(ENV_WIDTH, ENV_HEIGHT);
				float canvas_px <- env_max / max(0.0001, #px);
				float s <- min(max(canvas_px / 650.0, 0.44), 1.45);
				float u <- s * #px;

				float ox <- 6.0 * u;
				float oy <- 6.0 * u;
				float pw <- 246.0 * u;
				float ph <- 112.0 * u;
				float tx <- ox + 8.0 * u;

				draw rectangle(pw, ph) at: {ox + pw / 2.0, oy + ph / 2.0}
					 color: rgb(20, 28, 22) border: rgb(95, 160, 95);
				draw rectangle(pw, 19.0 * u) at: {ox + pw / 2.0, oy + 9.5 * u}
					 color: rgb(35, 56, 38) border: rgb(95, 160, 95);
				draw line([{ox + 6.0 * u, oy + 52.0 * u}, {ox + pw - 6.0 * u, oy + 52.0 * u}])
					 color: rgb(65, 95, 68);
				draw line([{ox + 6.0 * u, oy + 87.0 * u}, {ox + pw - 6.0 * u, oy + 87.0 * u}])
					 color: rgb(65, 95, 68);

				int f_head <- max(6, int(round(9.5 * s)));
				int f_time <- max(5, int(round(9.0 * s)));
				int f_body <- max(5, int(round(8.5 * s)));

				int days <- int(sim_minutes / 1440);
				int hours <- int((sim_minutes mod 1440) / 60);
				int mins <- sim_minutes mod 60;
				string time_str <- (hours < 10 ? "0" : "") + hours + ":" + (mins < 10 ? "0" : "") + mins;

				draw "ASF MULTI-PEN MONITOR"
					 at: {tx, oy + 10.0 * u} color: rgb(255, 215, 110)
					 font: font("Arial", f_head, #bold) anchor: #left_center;

				draw "Day " + days + "/" + SIM_DAYS + " (" + time_str + ")  |  Init: [" + initial_infected_pens_label + "]"
					 at: {tx, oy + 30.0 * u} color: rgb(245, 248, 242)
					 font: font("Arial", f_time, #bold) anchor: #left_center;
				draw "" + length(PigPen) + " Pens (" + num_cols + "x" + num_rows + ")  |  Policy: " + farmer_movement_policy
					 at: {tx, oy + 43.0 * u} color: rgb(185, 215, 185)
					 font: font("Arial", f_body, #bold) anchor: #left_center;

				int total_s <- int(PigPen sum_of (each.susceptible_count));
				int total_e <- int(PigPen sum_of (each.exposed_count));
				int total_i <- int(PigPen sum_of (each.infected_count));
				int total_r <- int(PigPen sum_of (each.recovered_count));
				int total_d <- int(PigPen sum_of (each.dead_count));

				draw circle(2.4 * u) at: {tx + 3.0 * u, oy + 62.0 * u} color: rgb(100, 230, 120);
				draw "S:" + total_s + "  R(365d):" + total_r + "  D:" + total_d
					 at: {tx + 9.0 * u, oy + 62.0 * u} color: rgb(170, 235, 175)
					 font: font("Arial", f_body, #bold) anchor: #left_center;

				rgb sick_c <- (total_e + total_i > 0) ? rgb(255, 130, 80) : rgb(165, 180, 165);
				draw circle(2.4 * u) at: {tx + 3.0 * u, oy + 76.0 * u} color: sick_c;
				draw "E:" + total_e + "  I:" + total_i + "  InfPens:" + (PigPen count (each.ever_infected)) + "/" + length(PigPen)
					 at: {tx + 9.0 * u, oy + 76.0 * u} color: sick_c
					 font: font("Arial", f_body, #bold) anchor: #left_center;

				int carriers <- Farmer count (each.has_pathogen);
				float max_vf <- empty(Farmer) ? 0.0 : float(Farmer max_of (each.fomite_load));
				rgb fm_color <- (carriers > 0) ? rgb(255, 95, 85) : rgb(115, 235, 125);
				draw circle(2.4 * u) at: {tx + 3.0 * u, oy + 99.0 * u} color: fm_color;
				draw "Farmers:" + length(Farmer) + " (Car:" + carriers + ", Vf:" + (max_vf with_precision 2) + ") | " + detection_mode
					 at: {tx + 9.0 * u, oy + 99.0 * u} color: fm_color
					 font: font("Arial", f_body, #bold) anchor: #left_center;
			}

			event mouse_down action: select_pen_click;
		}

		// ==================== LAYER 2: PIG PEN DETAIL ====================
		display "Pig Pen Detail" type: opengl axes: false antialias: true background: rgb(28, 32, 40) {
			camera #default location: {detail_cam_x, detail_cam_y, detail_cam_z}
				   target: {detail_cam_x, detail_cam_y, 0.0} dynamic: detail_cam_dynamic;

			graphics "detail_background" {
				if (selected_pen != nil) {
					PigPen sp <- PigPen(selected_pen);
					draw pen_bg_img size: {PEN_WIDTH, PEN_HEIGHT} at: sp.location;
					rgb bcol <- sp.is_isolated ? rgb(80, 200, 255) : rgb(255, 200, 50);
					draw rectangle(PEN_WIDTH + 2.0, PEN_HEIGHT + 2.0) at: sp.location
						 color: rgb(0, 0, 0, 0) border: bcol width: 2;
				}
			}

			species FarmPig aspect: detail;
			species PenTrough aspect: detail;
			species Farmer aspect: detail;

			graphics "detail_grid" {
				if (selected_pen != nil) {
					PigPen sp <- PigPen(selected_pen);
					point origin <- sp.pen_origin;
					rgb grid_color <- rgb(255, 255, 255, 25);
					loop gx from: 0 to: int(PEN_WIDTH) step: 10 {
						draw line([{origin.x + gx, origin.y}, {origin.x + gx, origin.y + PEN_HEIGHT}]) color: grid_color width: 1;
					}
					loop gy from: 0 to: int(PEN_HEIGHT) step: 10 {
						draw line([{origin.x, origin.y + gy}, {origin.x + PEN_WIDTH, origin.y + gy}]) color: grid_color width: 1;
					}
				}
			}

			overlay position: {0, 0} size: {0, 0} transparency: 0.05 {
				float env_max <- max(ENV_WIDTH, ENV_HEIGHT);
				float canvas_px <- env_max / max(0.0001, #px);
				float s <- min(max(canvas_px / 445.0, 0.58), 2.20);
				float u <- s * #px;
				float ox <- 8.0 * u;
				float oy <- 8.0 * u;
				float pw <- 295.0 * u;
				float ph <- 150.0 * u;
				float tx <- ox + 10.0 * u;

				draw rectangle(pw, ph) at: {ox + pw / 2.0, oy + ph / 2.0}
					 color: rgb(18, 25, 34) border: rgb(235, 185, 65);
				draw rectangle(pw, 25.0 * u) at: {ox + pw / 2.0, oy + 12.5 * u}
					 color: rgb(32, 46, 64) border: rgb(235, 185, 65);
				draw line([{ox + 8.0 * u, oy + 68.0 * u}, {ox + pw - 8.0 * u, oy + 68.0 * u}]) color: rgb(65, 85, 110);
				draw line([{ox + 8.0 * u, oy + 114.0 * u}, {ox + pw - 8.0 * u, oy + 114.0 * u}]) color: rgb(65, 85, 110);

				int f_head <- max(6, int(round(11.0 * s)));
				int f_body <- max(5, int(round(9.5 * s)));

				if (selected_pen != nil) {
					PigPen sp <- PigPen(selected_pen);
					draw "PEN DETAIL - PEN " + sp.pen_id + " (ZONE " + sp.zone_id + ")"
						 at: {tx, oy + 13.0 * u} color: rgb(255, 215, 110)
						 font: font("Arial", f_head, #bold) anchor: #left_center;

					string st <- sp.is_isolated ? "ISOLATED (Day " + sp.isolated_day + ")" :
						((sp.infected_count > 0) ? "ACTIVE ASF OUTBREAK" : (sp.exposed_count > 0 ? "LATENT EXPOSURE" : "HEALTHY"));
					rgb sc <- sp.is_isolated ? rgb(90, 210, 255) : ((sp.infected_count > 0) ? rgb(255, 100, 85) : rgb(120, 235, 135));
					draw "Status : " + st + "  |  Src: " + sp.first_infection_source
						 at: {tx, oy + 39.0 * u} color: sc font: font("Arial", f_body, #bold) anchor: #left_center;

					draw "EnvLoad: " + (sp.env_load with_precision 2) + "  |  DFI Drop: " + ((sp.dfi_drop_ratio * 100.0) with_precision 1) + "%"
						 at: {tx, oy + 56.0 * u} color: rgb(225, 235, 248) font: font("Arial", f_body, #bold) anchor: #left_center;

					float avg_w <- (sp.alive_count > 0) ? (sp.total_weight_alive / float(sp.alive_count)) : 0.0;
					draw "Alive  : " + sp.alive_count + "/" + PIGS_PER_PEN + "  |  Avg Wt: " + (avg_w with_precision 1) + " kg"
						 at: {tx, oy + 82.0 * u} color: rgb(190, 215, 240) font: font("Arial", f_body, #bold) anchor: #left_center;
					draw "Pen DFI: " + (sp.pen_daily_dfi with_precision 1) + " / " + (sp.pen_expected_dfi with_precision 1) + " kg/day"
						 at: {tx, oy + 100.0 * u} color: rgb(215, 228, 242) font: font("Arial", f_body, #bold) anchor: #left_center;

					draw "S:" + sp.susceptible_count + "  E:" + sp.exposed_count + "  I:" + sp.infected_count + "  R:" + sp.recovered_count + "  D:" + sp.dead_count
						 at: {tx, oy + 132.0 * u} color: rgb(255, 195, 115) font: font("Arial", f_body, #bold) anchor: #left_center;
				}
			}
		}

		// ==================== CHART 1: AVERAGE WEIGHT PER PEN ====================
		display AvgWeightPerPen name: "AvgWeightPerPen" type: 2d refresh: every(1440#cycles) {
			chart "Average Weight of Alive Pigs per Pen (kg)" type: histogram {
				datalist legend: get_pen_labels() value: get_pen_avg_weights();
			}
		}

		// ==================== CHART 2: SELECTED PEN STATS ====================
		display SelectedPenStats name: "SelectedPenStats" type: 2d refresh: every(1440#cycles) {
			chart "Selected Pen - Cumulative Feed Intake (CFI)" type: series position: {0.0, 0.0} size: {1.0, 0.5} {
				datalist legend: get_selected_pen_pig_labels() value: get_selected_pen_pig_cfis();
			}
			chart "Selected Pen - Body Weight (kg)" type: series position: {0.0, 0.5} size: {1.0, 0.5} {
				datalist legend: get_selected_pen_pig_labels() value: get_selected_pen_pig_weights();
			}
		}

		// ==================== CHART 3: PLF-DFI ANOMALY MONITOR (SELECTED PEN) ====================
		display PLF_DFI_Monitor name: "PLF DFI Monitor" type: 2d refresh: every(1440#cycles) {
			chart "Selected Pen Daily Feed Intake vs Expected (PLF Signal)" type: series {
				data "Actual Pen DFI (kg)" value: (get_active_pen() != nil ? get_active_pen().pen_daily_dfi : 0.0) color: #dodgerblue;
				data "Expected Target DFI (kg)" value: (get_active_pen() != nil ? get_active_pen().pen_expected_dfi : 0.0) color: #limegreen;
			}
		}

		// ==================== CHART 4: INDIVIDUAL PIG DFI (PIG 0) ====================
		display DFIPig0 name: "DFIPig0" type: 2d refresh: every(1440#cycles) {
			chart "DFI vs Target DFI (Index Pig 0)" type: series {
				data "DFI" value: (!empty(FarmPig) ? FarmPig[0].dfi : 0.0) color: #dodgerblue;
				data "Target DFI" value: (!empty(FarmPig) ? FarmPig[0].target_dfi : 0.0) color: #orange;
			}
		}

		// ==================== CHART 5: SEIR-D EPIDEMIC PROGRESSION ====================
		display SEIR_Epidemic name: "SEIR-D Epidemic" type: 2d refresh: every(1440#cycles) {
			chart "Farm-Wide ASF SEIR-D Progression" type: series {
				data "Susceptible (S)" value: int(PigPen sum_of (each.susceptible_count)) color: #dodgerblue;
				data "Exposed (E)" value: int(PigPen sum_of (each.exposed_count)) color: #orange;
				data "Infected (I)" value: int(PigPen sum_of (each.infected_count)) color: #red;
				data "Recovered (R)" value: int(PigPen sum_of (each.recovered_count)) color: #limegreen;
				data "Dead (D)" value: int(PigPen sum_of (each.dead_count)) color: #gray;
			}
		}

		// ==================== CHART 6: 4-PATHWAY CAUSAL ATTRIBUTION ====================
		display PathwayStats name: "Pathway Attribution" type: 2d refresh: every(1440#cycles) {
			chart "Cumulative Infections by Causal Pathway" type: series {
				data "Direct (Within-Pen)" value: cum_inf_direct color: #crimson;
				data "Slatted Wall (Adjacent)" value: cum_inf_wall color: #orange;
				data "Farmer Fomite (Human)" value: cum_inf_farmer color: #purple;
				data "Environment / Trough" value: cum_inf_env color: #teal;
			}
		}
	}
}


// =====================================================================
//         EXPERIMENT 2: HIGH-SPEED HEADLESS (EXP-01 .. EXP-06)
// =====================================================================
/**
 * Zero-GUI headless experiment for reproducible batch / Monte Carlo / LHS / Cloud execution.
 * Works directly with `gama-headless` XML runner and GAMA Server WebSocket.
 */
experiment TwoLayerFarmHeadless type: gui {
	parameter "headless_mode" var: headless_mode init: true;
	parameter "enable_csv_export" var: enable_csv_export init: true;
	parameter "scenario_name" var: scenario_name init: "headless_run";
	parameter "output_dir" var: output_dir init: "../includes/output";
	parameter "run_seed" var: run_seed init: 1;

	parameter "NUM_PENS" var: NUM_PENS init: 20;
	parameter "PENS_PER_ROW" var: PENS_PER_ROW init: 5;
	parameter "PIGS_PER_PEN" var: PIGS_PER_PEN init: 20;
	parameter "initial_infected_pen" var: initial_infected_pen init: 1;
	parameter "initial_infected_pen_str" var: initial_infected_pen_str init: "";
	parameter "initial_infected_pigs" var: initial_infected_pigs init: 1;
	parameter "SIM_DAYS" var: SIM_DAYS init: 60;
	parameter "sim_step_minutes" var: sim_step_minutes init: 15;
	parameter "epi_step_minutes" var: epi_step_minutes init: 15;
	parameter "enable_pig_movement_sim" var: enable_pig_movement_sim init: false;

	parameter "beta_within" var: beta_within init: 1.05;
	parameter "beta_between" var: beta_between init: 0.46;
	parameter "beta_env" var: beta_env init: 0.12;
	parameter "mean_latent_days" var: mean_latent_days init: 4.0;
	parameter "mean_infectious_days" var: mean_infectious_days init: 5.0;
	parameter "latent_shape_k" var: latent_shape_k init: 16;
	parameter "infectious_shape_k" var: infectious_shape_k init: 16;
	parameter "exponential_waiting_times" var: exponential_waiting_times init: false;
	parameter "case_fatality_rate" var: case_fatality_rate init: 0.95;
	parameter "immunity_days" var: immunity_days init: 365.0;
	parameter "carcass_removal_hours" var: carcass_removal_hours init: 12.0;
	parameter "carcass_infectivity_weight" var: carcass_infectivity_weight init: 0.25;

	parameter "env_shed_rate" var: env_shed_rate init: 0.30;
	parameter "env_decay_rate" var: env_decay_rate init: 0.15;

	parameter "enable_direct_pathway" var: enable_direct_pathway init: true;
	parameter "enable_wall_pathway" var: enable_wall_pathway init: true;
	parameter "enable_human_pathway" var: enable_human_pathway init: true;
	parameter "enable_env_pathway" var: enable_env_pathway init: true;

	parameter "NUM_FARMERS" var: NUM_FARMERS init: 2;
	parameter "farmer_movement_policy" var: farmer_movement_policy init: "serpentine";
	parameter "visits_per_day" var: visits_per_day init: 2.0;
	parameter "visit_duration_min" var: visit_duration_min init: 6;
	parameter "p_pickup" var: p_pickup init: 0.40;
	parameter "p_drop" var: p_drop init: 0.30;
	parameter "fomite_decay_per_visit" var: fomite_decay_per_visit init: 0.25;
	parameter "fomite_decay_per_day" var: fomite_decay_per_day init: 0.50;
	parameter "biosecurity_compliance" var: biosecurity_compliance init: 0.0;
	parameter "disinfection_efficacy" var: disinfection_efficacy init: 0.90;

	parameter "detection_mode" var: detection_mode init: "none";
	parameter "plf_dfi_drop_threshold" var: plf_dfi_drop_threshold init: 0.15;
	parameter "mortality_detect_threshold" var: mortality_detect_threshold init: 1;
	parameter "detection_response_delay_days" var: detection_response_delay_days init: 0;
	parameter "isolate_blocks_wall" var: isolate_blocks_wall init: true;

	output {
	}
}
