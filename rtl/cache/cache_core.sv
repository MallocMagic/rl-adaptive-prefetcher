// Blocking, tag-only cache core for M1 (demand-only).
//
// Timing, with A = cycle in which the demand is accepted and memory always ready:
//   hit : resp_valid in A+1
//   miss: mem_req in A+1, mem_resp and fill event in A+1+MEM_LAT, resp_valid in A+MEM_LAT+2
// A new demand can be accepted in the cycle of the previous response, so consecutive
// hits are accepted every cycle. A fill commits one cycle before the miss response, so a
// demand accepted together with that response already sees the new line.
//
// Ports marked [M2] are extension points with a constant value in M1.
module cache_core
  import cache_pkg::*;
#(
  parameter int unsigned CAPACITY_BYTES  = 4096,
  parameter int unsigned WAYS            = 2,
  parameter int unsigned MAX_OUTSTANDING = 1,
  parameter int unsigned CNT_W           = 32,
  parameter bit          FATAL_ON_ERR    = 1'b1,  // simulation: stop on a bad memory response
  // Derived, do not override.
  parameter int unsigned ID_W = (MAX_OUTSTANDING > 1) ? $clog2(MAX_OUTSTANDING) : 1
) (
  input  logic                          clk,
  input  logic                          rst,             // synchronous, active high

  // Request / response
  input  logic                          req_valid,
  output logic                          req_ready,       // from registered state (and rst) only
  input  logic [LINE_ADDR_W-1:0]        req_line,
  input  logic                          req_we,          // no effect: writes behave as reads
  input  logic                          req_is_prefetch, // [M2] must be 0
  output logic                          resp_valid,
  output logic                          resp_hit,
  output logic                          resp_is_prefetch, // [M2] 0
  output logic                          resp_merged,      // [M2] 0

  // Memory
  output logic                          mem_req_valid,
  input  logic                          mem_req_ready,
  output logic [ID_W-1:0]               mem_req_id,
  output logic [LINE_ADDR_W-1:0]        mem_req_line,
  output logic                          mem_req_we,      // 0: no write traffic is modelled
  input  logic                          mem_resp_valid,  // no backpressure
  input  logic [ID_W-1:0]               mem_resp_id,
  input  logic [LINE_ADDR_W-1:0]        mem_resp_line,

  // Flush: invalidates the cache only. One flush per rising request (see docs/M1_CACHE.md).
  input  logic                          flush_req,
  output logic                          flush_done,

  // Events, valid in the cycle whose ending edge commits the fill
  output logic                          fill_valid,
  output logic [LINE_ADDR_W-1:0]        fill_line,
  output logic                          fill_is_prefetch, // [M2] 0
  output logic                          evict_valid,
  output logic [LINE_ADDR_W-1:0]        evict_line,
  output logic                          evict_marker,     // [M2] 0: unused-prefetch marker

  // Duplicate-check probe [M2]: accepted but never answered in M1
  input  logic                          probe_valid,
  input  logic [LINE_ADDR_W-1:0]        probe_line,
  output logic                          probe_rsp_valid,
  output logic                          probe_in_cache,
  output logic                          probe_in_flight,

  // Saturating counters since reset, and their value at the last flush
  output logic [NUM_CNT-1:0][CNT_W-1:0] cnt_live,
  output logic [NUM_CNT-1:0][CNT_W-1:0] cnt_snap,

  // Sticky until reset
  output logic                          err_bad_resp_id,
  output logic                          err_stale_resp,
  output logic                          err_resp_line_mismatch
);

  localparam int unsigned NUM_SETS = CAPACITY_BYTES / (LINE_BYTES * WAYS);

  // Configurations M1 does not implement are rejected at elaboration.
  if (WAYS != 2) begin : g_chk_ways
    $fatal(1, "cache_core: only WAYS = 2 is implemented");
  end
  if (MAX_OUTSTANDING != 1) begin : g_chk_outstanding
    $fatal(1, "cache_core: M1 implements MAX_OUTSTANDING = 1 only");
  end
  if (NUM_SETS < 2 || (NUM_SETS & (NUM_SETS - 1)) != 0
      || NUM_SETS * LINE_BYTES * WAYS != CAPACITY_BYTES) begin : g_chk_sets
    $fatal(1, "cache_core: the number of sets must be a power of two, at least 2");
  end

  logic flush_active_q, flush_armed_q, flush_done_q;
  logic trk_free;

  // ---------------------------------------------------------------- demand path
  logic accept, hit, miss, fill;

  assign req_ready = !rst && trk_free && !flush_active_q;
  assign accept    = req_valid && req_ready;
  assign miss      = accept && !hit;

  logic resp_valid_q, resp_hit_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      resp_valid_q <= 1'b0;
      resp_hit_q   <= 1'b0;
    end else begin
      resp_valid_q <= (accept && hit) || fill;
      resp_hit_q   <= accept && hit;
    end
  end
  assign resp_valid = !rst && resp_valid_q;
  assign resp_hit   = !rst && resp_hit_q;

  // ---------------------------------------------------------------- flush
  // The clear waits for the tracker to be free, i.e. for an outstanding miss to be filled.
  // The response of the last demand is delivered no later than the clear cycle.
  logic clear;
  assign clear = flush_active_q && !flush_done_q && trk_free;

  always_ff @(posedge clk) begin
    if (rst) begin
      flush_active_q <= 1'b0;
      flush_armed_q  <= 1'b1;
      flush_done_q   <= 1'b0;
    end else begin
      flush_done_q <= clear;
      if (flush_done_q) begin
        flush_active_q <= 1'b0;
      end else if (!flush_active_q) begin
        if (!flush_req) begin
          flush_armed_q <= 1'b1;
        end else if (flush_armed_q) begin
          flush_active_q <= 1'b1;
          flush_armed_q  <= 1'b0;
        end
      end
    end
  end
  assign flush_done = !rst && flush_done_q;

  // ---------------------------------------------------------------- storage and tracker
  logic victim_valid;

  cache_tags #(.NUM_SETS(NUM_SETS)) u_tags (
    .clk, .rst,
    .lookup_line (req_line),
    .lookup_hit  (hit),
    .touch       (accept && hit),
    .fill        (fill),
    .fill_line   (fill_line),
    .victim_valid(victim_valid),
    .victim_line (evict_line),
    .clear       (clear)
  );

  cache_tracker #(.MAX_OUTSTANDING(MAX_OUTSTANDING), .ID_W(ID_W)) u_tracker (
    .clk, .rst,
    .alloc     (miss),
    .alloc_line(req_line),
    .free      (trk_free),
    .mem_req_valid, .mem_req_ready, .mem_req_id, .mem_req_line,
    .mem_resp_valid, .mem_resp_id, .mem_resp_line,
    .fill      (fill),
    .fill_line (fill_line),
    .err_bad_resp_id, .err_stale_resp, .err_resp_line_mismatch
  );

  assign mem_req_we  = 1'b0;
  assign fill_valid  = fill;
  assign evict_valid = fill && victim_valid;

  // ---------------------------------------------------------------- counters
  logic [NUM_CNT-1:0] cnt_inc;
  assign cnt_inc[CNT_ACCESS] = accept;
  assign cnt_inc[CNT_HIT]    = accept && hit;
  assign cnt_inc[CNT_MISS]   = miss;
  assign cnt_inc[CNT_EVICT]  = evict_valid;

  always_ff @(posedge clk) begin
    if (rst) begin
      cnt_live <= '0;
      cnt_snap <= '0;
    end else begin
      for (int i = 0; i < int'(NUM_CNT); i++) begin
        if (cnt_inc[i] && !(&cnt_live[i])) cnt_live[i] <= cnt_live[i] + 1'b1;
      end
      if (clear) cnt_snap <= cnt_live;
    end
  end

  // ---------------------------------------------------------------- M2 extension points
  assign resp_is_prefetch = 1'b0;
  assign resp_merged      = 1'b0;
  assign fill_is_prefetch = 1'b0;
  assign evict_marker     = 1'b0;
  assign probe_rsp_valid  = 1'b0;
  assign probe_in_cache   = 1'b0;
  assign probe_in_flight  = 1'b0;

  logic unused_m1;
  assign unused_m1 = &{1'b0, req_we, req_is_prefetch, probe_valid, probe_line};

`ifndef SYNTHESIS
  a_no_prefetch: assert property (@(posedge clk) disable iff (rst) req_valid |-> !req_is_prefetch)
    else $fatal(1, "cache_core: prefetch requests are not supported in M1");
  a_no_probe: assert property (@(posedge clk) disable iff (rst) !probe_valid)
    else $fatal(1, "cache_core: probes are not supported in M1");
  a_no_collision: assert property (@(posedge clk) disable iff (rst) !(accept && fill))
    else $fatal(1, "cache_core: demand accepted in a fill cycle");
  if (FATAL_ON_ERR) begin : g_fatal_on_err
    a_resp_ok: assert property (@(posedge clk) disable iff (rst)
        !(err_bad_resp_id || err_stale_resp || err_resp_line_mismatch))
      else $fatal(1, "cache_core: invalid memory response (bad_id=%b stale=%b line_mismatch=%b)",
                  err_bad_resp_id, err_stale_resp, err_resp_line_mismatch);
  end
`endif

endmodule
