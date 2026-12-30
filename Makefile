# M1 cache: lint, build and test with Verilator (developed with 5.046).
#
#   make            lint + reference-model tests + directed/random RTL tests
#   make trace      compare with cache_sim.py on real traces; needs
#                     REF_DIR   = directory with cache_sim.py [and baseline_none.json]
#                     TRACE_DIR = directory with *.trace files
#   make clean
#
# Builds and runs are independent: use e.g. "make -j4 -O" to run them in parallel.

VERILATOR ?= verilator
PYTHON    ?= python3
BUILD     := sim/build

# MEM_LAT values for the directed tests: the agreed sweep plus the minimum.
MEM_LATS   ?= 1 16 32 64
SEEDS      ?= 1234 1 2 3
# MEM_LAT values for the trace comparison: cache_sim.py baselines plus the agreed sweep.
TRACE_LATS ?= 1 2 4 8 20 16 32 64

RTL := $(addprefix rtl/cache/,cache_pkg.sv cache_tags.sv cache_tracker.sv cache_core.sv cache_subsystem.sv)
MEM := tb/mem_model.sv

# Testbench style: blocking assignments in the software model, declaration initialisers and int
# variables wider than needed. The RTL itself is linted with plain -Wall (target lint).
VFLAGS := --binary --timing --assert -Wall -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL --quiet

.PHONY: all lint pytest directed run_sat negative trace trace_dense trace_spaced clean
.DELETE_ON_ERROR:
all: lint pytest directed negative

lint:
	$(VERILATOR) --lint-only -Wall --quiet --top-module cache_subsystem $(RTL)
	$(VERILATOR) --lint-only -Wall --quiet -GCAPACITY_BYTES=8192 --top-module cache_subsystem $(RTL)
	@echo "lint: clean"

pytest:
	$(PYTHON) -B python/reference/test_eq_model.py

# Three binaries; the memory latency is chosen at run time with +mem_lat.
# "sat" uses 4-bit counters to check saturation.
build = mkdir -p $(@D) && ($(VERILATOR) $(VFLAGS) $(1) --Mdir $(@D) $(RTL) $(MEM) $< > $(@D)/build.log 2>&1 || (cat $(@D)/build.log; false))

$(BUILD)/m1/Vtb_m1_cache: tb/tb_m1_cache.sv $(MEM) $(RTL)
	$(call build,--top-module tb_m1_cache)

$(BUILD)/sat/Vtb_m1_cache: tb/tb_m1_cache.sv $(MEM) $(RTL)
	$(call build,--top-module tb_m1_cache -GCNT_W=4)

$(BUILD)/replay/Vtb_trace_replay: tb/tb_trace_replay.sv $(MEM) $(RTL)
	$(call build,--top-module tb_trace_replay)

# One target per run, so that "make -j" runs them side by side.
RUNS := $(foreach l,$(MEM_LATS),$(foreach s,$(SEEDS),run_$(l)_$(s)))
directed: $(RUNS) run_sat
define RUN_RULE
.PHONY: run_$(1)_$(2)
run_$(1)_$(2): $(BUILD)/m1/Vtb_m1_cache
	@$$< +mem_lat=$(1) +seed=$(2)
endef
$(foreach l,$(MEM_LATS),$(foreach s,$(SEEDS),$(eval $(call RUN_RULE,$(l),$(s)))))
run_sat: $(BUILD)/sat/Vtb_m1_cache
	@$<

# These runs must fail: they prove that the assertions and checkers stop a bad run.
negative: $(BUILD)/replay/Vtb_trace_replay
	@printf 'R 0 0x00000000 0\nR 0 0x00000002 0\nR 0 0x00000004 0\n' > $(BUILD)/dense.trace
	@$< +trace=$(BUILD)/dense.trace > $(BUILD)/dense.log
	@if $< +trace=$(BUILD)/dense.trace +neg_resp > $(BUILD)/neg_resp.log 2>&1; then \
	  echo "negative: invalid response was NOT caught"; false; fi
	@grep -q "invalid memory response" $(BUILD)/neg_resp.log
	@if $< +trace=$(BUILD)/dense.trace +gap=0 +min_spacing=8 \
	  > $(BUILD)/neg_spacing.log 2>&1; then echo "negative: spacing violation was NOT caught"; false; fi
	@grep -q "demand spacing" $(BUILD)/neg_spacing.log
	@for g in WAYS=4 MAX_OUTSTANDING=2 CAPACITY_BYTES=6144; do \
	  if $(VERILATOR) --lint-only -Wall --quiet -G$$g --top-module cache_subsystem $(RTL) > /dev/null 2>&1; then \
	    echo "negative: unsupported configuration $$g was NOT rejected"; exit 1; fi; done
	@echo "negative: all invalid cases are caught"

# trace_dense: demands back to back, as in cache_sim.py. trace_spaced: at least 8 cycles
# between acceptances (gap 7 after each response). Each uses up to 3 worker processes.
COMPARE = $(PYTHON) -B scripts/compare_trace_replay.py --ref "$(REF_DIR)" --traces "$(TRACE_DIR)" --build $(BUILD) --jobs 3
trace: trace_dense trace_spaced
trace_dense trace_spaced: $(BUILD)/replay/Vtb_trace_replay
	@test -n "$(REF_DIR)" -a -n "$(TRACE_DIR)" || (echo "set REF_DIR and TRACE_DIR"; false)
	$(COMPARE) $(if $(filter trace_spaced,$@),--lat 16 32 64 --gap 7,--lat $(TRACE_LATS))

clean:
	rm -rf $(BUILD)
