// One-entry transaction tracker: FREE -> RESERVED -> ISSUED -> FREE.
//
// Owns the memory request handshake and checks every memory response. A response is
// used only if its ID is in range, the entry is ISSUED and the echoed line matches.
// Any other response changes nothing except one sticky error flag (cleared by reset).
//
// M1 has exactly one entry with ID 0. Several entries, ID allocation and an issue-order
// FIFO are needed before prefetches are added; they are deliberately not built here.
module cache_tracker
  import cache_pkg::*;
#(
  parameter int unsigned MAX_OUTSTANDING = 1,
  parameter int unsigned ID_W            = 1
) (
  input  logic                   clk,
  input  logic                   rst,

  input  logic                   alloc,         // legal only while free = 1
  input  logic [LINE_ADDR_W-1:0] alloc_line,
  output logic                   free,

  output logic                   mem_req_valid,
  input  logic                   mem_req_ready,
  output logic [ID_W-1:0]        mem_req_id,
  output logic [LINE_ADDR_W-1:0] mem_req_line,

  input  logic                   mem_resp_valid,
  input  logic [ID_W-1:0]        mem_resp_id,
  input  logic [LINE_ADDR_W-1:0] mem_resp_line,

  output logic                   fill,          // valid response in this cycle
  output logic [LINE_ADDR_W-1:0] fill_line,

  output logic                   err_bad_resp_id,
  output logic                   err_stale_resp,
  output logic                   err_resp_line_mismatch
);

  trk_state_e             state_q;
  logic [LINE_ADDR_W-1:0] line_q;

  assign free          = (state_q == TRK_FREE);
  assign mem_req_valid = !rst && (state_q == TRK_RESERVED);
  assign mem_req_id    = '0;
  assign mem_req_line  = line_q;
  assign fill_line     = line_q;

  // Response checks, in priority order.
  logic bad_id, stale, mismatch;
  always_comb begin
    bad_id   = 1'b0;
    stale    = 1'b0;
    mismatch = 1'b0;
    fill     = 1'b0;
    if (mem_resp_valid && !rst) begin
      if      (32'(mem_resp_id) >= MAX_OUTSTANDING) bad_id   = 1'b1;
      else if (state_q != TRK_ISSUED)               stale    = 1'b1;
      else if (mem_resp_line != line_q)             mismatch = 1'b1;
      else                                          fill     = 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state_q                <= TRK_FREE;
      line_q                 <= '0;
      err_bad_resp_id        <= 1'b0;
      err_stale_resp         <= 1'b0;
      err_resp_line_mismatch <= 1'b0;
    end else begin
      unique case (state_q)
        TRK_FREE:     if (alloc) begin
                        state_q <= TRK_RESERVED;
                        line_q  <= alloc_line;
                      end
        TRK_RESERVED: if (mem_req_ready) state_q <= TRK_ISSUED;
        TRK_ISSUED:   if (fill)          state_q <= TRK_FREE;
        default:      state_q <= TRK_FREE;
      endcase
      if (bad_id)   err_bad_resp_id        <= 1'b1;
      if (stale)    err_stale_resp         <= 1'b1;
      if (mismatch) err_resp_line_mismatch <= 1'b1;
    end
  end

`ifndef SYNTHESIS
  a_alloc_free: assert property (@(posedge clk) disable iff (rst) alloc |-> free)
    else $fatal(1, "cache_tracker: allocation while the entry is in use");
`endif

endmodule
