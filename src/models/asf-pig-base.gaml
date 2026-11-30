/**
 * Name: ASFPigBase
 * Description: Clean Precision-Feeding + ASF SEIR-D base species for multi-pen simulation.
 *              Preserves exact individual feed intake & growth dynamics from Nguyen-Ba et al. (2020)
 *              and Pham & Le (2024) while removing the unused 64x64 Background grid from farm.gaml
 *              and fixing dead-pig (seir = 4) handling so dead pigs stop eating, growing, and occupying troughs.
 */

model ASFPigBase

import './config.gaml'
import './trough.gaml'

global {
	// Standard single-pen coordinates matching background.png (100 x 100 local space)
	list<point> trough_locs <- [{51.0, 22.0}, {58.5, 22.0}, {68.0, 22.0}, {76.0, 22.0}, {85.0, 22.0}];
	list<point> water_locs <- [{2.0, 60.0}, {2.0, 70.0}, {2.0, 80.0}, {2.0, 90.0}];
}

/**
 * ASFPigBase - Base pig agent combining Precision Livestock Farming (PLF) growth/feeding
 * behavior with ASF SEIR-D epidemiological state variables.
 *
 * Behavior IDs (current):
 *   0: relax       1: go-in      2: wait      3: eat       4: go-out
 *   5: satiety     6: drink      7: post-drink 8: excrete  9: dead
 *
 * SEIR-D States (seir):
 *   0: Susceptible (S)
 *   1: Exposed / Latent (E) — NOT infectious
 *   2: Infectious (I)       — sheds virus & exhibits anorexia (k1 feed-intake drop)
 *   3: Recovered (R)        — immune for 1 year (365 days) per veterinary expert input
 *   4: Dead (D)             — carcass may retain virus until removed
 */
species ASFPigBase {
	int id <- 0;

	// ==================== GROWTH & PRECISION FEEDING (Nguyen-Ba 2020; Pham & Le 2024) ====================
	float a <- 320.0;
	float b <- 0.00123;
	float fi <- 0.0;
	float init_weight <- 22.5;
	float weight <- 22.5;

	float target_dfi <- 2.0;
	float target_cfi <- 2.0;
	float dfi <- 2.0;
	float cfi <- 2.0;

	int current <- 0;
	int duration <- 0;

	int excrete_count <- 0;
	int eat_count <- 0;
	int excrete_each_day <- 3;

	// ==================== ASF SEIR-D EPIDEMIOLOGICAL ATTRIBUTES ====================
	int seir <- 0;                      // 0=S, 1=E, 2=I, 3=R, 4=D
	float expose_time <- 0.0;           // Elapsed minutes in E
	float infect_time <- 0.0;           // Elapsed minutes in I
	float shed_time <- 0.0;             // Elapsed minutes in R (365-day immunity window)
	float carcass_age_minutes <- 0.0;   // Elapsed minutes since death (for carcass removal)
	bool carcass_removed <- false;

	float target_expose_minutes <- 4.0 * 1440.0;
	float target_infect_minutes <- 5.0 * 1440.0;
	float immunity_duration_minutes <- 365.0 * 1440.0;

	int expose_count_per_day <- 0;
	int recover_count <- 0;

	// PLF perturbation parameters (Nguyen-Ba et al., 2020; Pham & Le, 2024)
	float k1 <- 0.42;   // Resistance (fractional DFI reduction during clinical illness)
	float k2 <- 1.59;   // Resilience (compensatory intake recovery after recovery)

	// Causal transmission tracking (EXP-01..05)
	bool ever_infected <- false;
	bool just_exposed <- false;
	string infection_source <- "none";  // "none", "index", "direct", "wall", "farmer", "env"
	int source_pen_id <- -1;
	int infector_id <- -1;
	int generation <- -1;               // 0 = index case, 1 = first-generation secondary, ...
	int infected_day <- -1;

	init {
		location <- get_relax_loc();

		a <- rnd(312.0, 328.0);
		b <- rnd(0.0011448, 0.0013152);
		fi <- 0.0;
		init_weight <- get_init_weight();
		weight <- init_weight;

		target_dfi <- calc_target_dfi();
		target_cfi <- target_dfi;
		dfi <- calc_dfi();
		cfi <- dfi;

		excrete_count <- 0;
		eat_count <- 0;
		excrete_each_day <- get_excrete_per_day();

		current <- 0;
		duration <- relax_time();
	}

	// ==================== LOCATION HELPERS (overridden by FarmPig with pen_offset) ====================
	point get_relax_loc {
		return {rnd(60.0, 95.0), rnd(60.0, 95.0)};
	}

	point get_gate_in_loc {
		return {rnd(40.0, 48.0), rnd(48.0, 56.0)};
	}

	point get_gate_out_loc {
		return {95.0, 48.0};
	}

	point get_drink_loc {
		return water_locs[rnd(length(water_locs) - 1)];
	}

	point get_excrete_loc {
		return {rnd(10.0, 40.0), rnd(60.0, 95.0)};
	}

	// ==================== TIME & PHYSIOLOGY HELPERS ====================
	int current_sim_minutes <- 0;

	int get_hour {
		return int((current_sim_minutes mod 1440) / 60);
	}

	int get_day {
		return int(current_sim_minutes / 1440);
	}

	bool is_start_of_day {
		return (current_sim_minutes mod 1440) = 0;
	}

	bool is_hungry {
		if (seir = 4) {
			return false;
		}
		int hour <- get_hour();
		float base_prob <- (-0.0007 * (hour ^ 4) + 0.0059 * (hour ^ 3) + 0.2453 * (hour ^ 2) + 0.0173 * hour + 4.0051) / 100.0;
		// Clinical ASF anorexia reduces feeding visits during infectious phase
		if (seir = 2) {
			return flip(0.55) and flip(base_prob);
		}
		return flip(base_prob);
	}

	int get_excrete_per_day {
		return rnd(2, 4);
	}

	float get_init_weight {
		return rnd(20.0, 25.0) with_precision 2;
	}

	int relax_time {
		return 60 - (cycle mod 60);
	}

	int eat_time {
		return rnd(5, 15);
	}

	int satiety_time {
		return rnd(5, 10);
	}

	int excrete_time {
		return rnd(1, 2);
	}

	// ==================== DFI, CFI & WEIGHT CALCULATORS ====================
	float calc_target_dfi {
		int ts <- 25;
		int t <- get_day();
		if (t < ts) {
			return (2.0 + float(t) / float(ts)) with_precision 2;
		}
		return 3.0;
	}

	float resistance {
		// Clinical infectious pigs exhibit full k1 feed-intake reduction;
		// prodromal pigs in the final 24h of latent period show mild early anorexia (0.5 * k1).
		if (seir = 2) {
			return k1;
		}
		if (seir = 1 and (target_expose_minutes - expose_time) <= 1440.0) {
			return 0.5 * k1;
		}
		return 0.0;
	}

	float resilience {
		if (expose_count_per_day = 0 and recover_count > 0 and (seir = 0 or seir = 3) and target_cfi > 0.0) {
			return (k2 * max(0.0, 1.0 - cfi / target_cfi)) with_precision 2;
		}
		return 0.0;
	}

	bool movement_active <- true;

	float calc_dfi {
		if (seir = 4) {
			return 0.0;
		}
		if (movement_active and eat_count = 0 and current_sim_minutes > 0) {
			return 0.0;
		}
		float mean_val <- calc_target_dfi() * (1.0 - resistance() + resilience());
		return max(0.0, rnd(mean_val - 0.5, mean_val + 0.5)) with_precision 2;
	}

	float calc_weight {
		return (init_weight + (a * (1.0 - exp(-b * (cfi + fi))))) with_precision 2;
	}

	// ==================== DAILY BEHAVIOR STATE MACHINE ====================
	action go_in {
		if (is_hungry()) {
			location <- get_gate_in_loc();
			current <- 1;
			duration <- 0;
		} else {
			current <- 0;
			duration <- relax_time();
		}
	}

	action wait {
		current <- 2;
	}

	action eat {
		// Overridden in FarmPig to use pen-local PenTrough list
	}

	action go_out {
		location <- get_gate_out_loc();
		current <- 4;
	}

	action release_trough {
		// Overridden in FarmPig to free occupied trough immediately upon death
	}

	action relax_after_eat {
		location <- get_relax_loc();
		current <- 5;
		duration <- satiety_time();
	}

	action drink {
		if (flip(0.8)) {
			location <- get_drink_loc();
			current <- 6;
			duration <- 1;
		} else {
			current <- 7;
			duration <- 0;
		}
	}

	action relax_after_drink {
		location <- get_relax_loc();
		current <- 7;
	}

	action excrete {
		if (flip(0.5) and excrete_count < excrete_each_day) {
			excrete_count <- excrete_count + 1;
			location <- get_excrete_loc();
			current <- 8;
			duration <- excrete_time();
		} else {
			current <- 0;
			duration <- relax_time();
		}
	}

	action relax_after_excrete {
		location <- get_relax_loc();
		current <- 0;
		duration <- relax_time();
	}

	action normal_routine {
		if (seir = 4 or current = 9) {
			return;
		}
		if (duration <= 0) {
			if (current = 0) { do go_in(); }
			else if (current = 1) { do wait(); }
			else if (current = 2) { do eat(); }
			else if (current = 3) { do go_out(); }
			else if (current = 4) { do relax_after_eat(); }
			else if (current = 5) { do drink(); }
			else if (current = 6) { do relax_after_drink(); }
			else if (current = 7) { do excrete(); }
			else if (current = 8) { do relax_after_excrete(); }
		} else {
			duration <- duration - 1;
		}
	}

	action refresh_per_day (int sim_min) {
		current_sim_minutes <- sim_min;
		if (sim_min > 0 and (sim_min mod 1440 = 0)) {
			target_dfi <- calc_target_dfi();
			if (seir = 4) {
				// Dead pigs consume zero feed and do not grow
				dfi <- 0.0;
			} else {
				target_cfi <- (target_cfi + target_dfi) with_precision 2;
				dfi <- calc_dfi();
				cfi <- (cfi + dfi) with_precision 2;
				weight <- calc_weight();
			}
			eat_count <- 0;
			excrete_count <- 0;
			excrete_each_day <- get_excrete_per_day();
			expose_count_per_day <- 0;
		}
	}
}
