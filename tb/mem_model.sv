// Fixed-latency memory model for M1 (simulation only): one request in flight.
// A request accepted in cycle M is answered in cycle M + MEM_LAT, echoing ID and line.
// +mem_lat=N overrides the parameter at run time, so one binary covers a latency sweep.
module mem_model
  import cache_pkg::*;
#(
  parameter int unsigned MEM_LAT = 32,
  parameter int unsigned ID_W    = 1
) (
  input  logic                   clk,
  input  logic                   rst,
  input  logic                   stall,        // test knob: refuse new requests

  input  logic                   req_valid,
  output logic                   req_ready,
  input  logic [ID_W-1:0]        req_id,
  input  logic [LINE_ADDR_W-1:0] req_line,

  output logic                   resp_valid,
  output logic [ID_W-1:0]        resp_id,
  output logic [LINE_ADDR_W-1:0] resp_line
);

  int unsigned latency;
  initial begin
    if (!$value$plusargs("mem_lat=%d", latency)) latency = MEM_LAT;
    if (latency < 1 || latency > 64) $fatal(1, "mem_model: MEM_LAT must be in 1..64");
  end

  int unsigned remaining_q;   // 0 = idle

  assign req_ready  = !rst && !stall && (remaining_q == 0);
  assign resp_valid = !rst && (remaining_q == 1);

  always_ff @(posedge clk) begin
    if (rst) begin
      remaining_q <= 0;
      resp_id     <= '0;
      resp_line   <= '0;
    end else if (req_valid && req_ready) begin
      remaining_q <= latency;
      resp_id     <= req_id;
      resp_line   <= req_line;
    end else if (remaining_q != 0) begin
      remaining_q <= remaining_q - 1;
    end
  end

endmodule
