// M1 top level: the demand port in front of cache_core.
//
// Takes 32-bit byte addresses and hands 26-bit line addresses to the core. In later
// milestones the prefetch queue, filter and arbiter belong here, between the demand port
// and the core. M1 ties the core's extension points off.
module cache_subsystem
  import cache_pkg::*;
#(
  parameter int unsigned CAPACITY_BYTES  = 4096,
  parameter int unsigned WAYS            = 2,
  parameter int unsigned MAX_OUTSTANDING = 1,
  parameter int unsigned CNT_W           = 32,
  parameter bit          FATAL_ON_ERR    = 1'b1,
  // Derived, do not override.
  parameter int unsigned ID_W = (MAX_OUTSTANDING > 1) ? $clog2(MAX_OUTSTANDING) : 1
) (
  input  logic                          clk,
  input  logic                          rst,

  input  logic                          req_valid,
  output logic                          req_ready,
  input  logic [ADDR_W-1:0]             req_addr,     // byte address
  input  logic                          req_we,
  input  logic [1:0]                    req_stream,   // unused in M1, for the prefetcher later
  output logic                          resp_valid,
  output logic                          resp_hit,

  output logic                          mem_req_valid,
  input  logic                          mem_req_ready,
  output logic [ID_W-1:0]               mem_req_id,
  output logic [LINE_ADDR_W-1:0]        mem_req_line,
  output logic                          mem_req_we,
  input  logic                          mem_resp_valid,
  input  logic [ID_W-1:0]               mem_resp_id,
  input  logic [LINE_ADDR_W-1:0]        mem_resp_line,

  input  logic                          flush_req,
  output logic                          flush_done,

  output logic                          fill_valid,
  output logic [LINE_ADDR_W-1:0]        fill_line,
  output logic                          fill_is_prefetch,
  output logic                          evict_valid,
  output logic [LINE_ADDR_W-1:0]        evict_line,
  output logic                          evict_marker,

  output logic [NUM_CNT-1:0][CNT_W-1:0] cnt_live,
  output logic [NUM_CNT-1:0][CNT_W-1:0] cnt_snap,

  output logic                          err_bad_resp_id,
  output logic                          err_stale_resp,
  output logic                          err_resp_line_mismatch
);

  logic resp_is_prefetch, resp_merged, probe_rsp_valid, probe_in_cache, probe_in_flight;

  cache_core #(
    .CAPACITY_BYTES (CAPACITY_BYTES),
    .WAYS           (WAYS),
    .MAX_OUTSTANDING(MAX_OUTSTANDING),
    .CNT_W          (CNT_W),
    .FATAL_ON_ERR   (FATAL_ON_ERR)
  ) u_core (
    .clk, .rst,
    .req_valid, .req_ready,
    .req_line       (req_addr[ADDR_W-1:OFFSET_W]),
    .req_we,
    .req_is_prefetch(1'b0),
    .resp_valid, .resp_hit, .resp_is_prefetch, .resp_merged,
    .mem_req_valid, .mem_req_ready, .mem_req_id, .mem_req_line, .mem_req_we,
    .mem_resp_valid, .mem_resp_id, .mem_resp_line,
    .flush_req, .flush_done,
    .fill_valid, .fill_line, .fill_is_prefetch,
    .evict_valid, .evict_line, .evict_marker,
    .probe_valid    (1'b0),
    .probe_line     ('0),
    .probe_rsp_valid, .probe_in_cache, .probe_in_flight,
    .cnt_live, .cnt_snap,
    .err_bad_resp_id, .err_stale_resp, .err_resp_line_mismatch
  );

  logic unused_m1;
  assign unused_m1 = &{1'b0, req_stream, req_addr[OFFSET_W-1:0], resp_is_prefetch, resp_merged,
                       probe_rsp_valid, probe_in_cache, probe_in_flight};

endmodule
