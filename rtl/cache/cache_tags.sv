// Tag, valid and LRU state of a 2-way set-associative cache (tag-only: no line data).
//
// Lookup is combinational. Touch, fill and clear commit at the clock edge that ends
// the cycle, so they are visible to lookups from the next cycle.
module cache_tags
  import cache_pkg::*;
#(
  parameter int unsigned NUM_SETS = 32
) (
  input  logic                   clk,
  input  logic                   rst,

  input  logic [LINE_ADDR_W-1:0] lookup_line,
  output logic                   lookup_hit,
  input  logic                   touch,         // make the way that hit lookup_line MRU

  input  logic                   fill,          // install fill_line as MRU
  input  logic [LINE_ADDR_W-1:0] fill_line,
  output logic                   victim_valid,  // the fill replaces a valid line
  output logic [LINE_ADDR_W-1:0] victim_line,

  input  logic                   clear          // invalidate everything, reset LRU
);

  localparam int unsigned SET_W = $clog2(NUM_SETS);
  localparam int unsigned TAG_W = LINE_ADDR_W - SET_W;

  logic [NUM_SETS-1:0] valid_q [2];
  logic [NUM_SETS-1:0] lru_way_q;               // way to replace next when both are valid
  logic [TAG_W-1:0]    tag_q [2][NUM_SETS];     // not reset: qualified by valid_q

  logic [SET_W-1:0] lookup_set, fill_set;
  logic [TAG_W-1:0] lookup_tag, fill_tag;
  assign {lookup_tag, lookup_set} = lookup_line;
  assign {fill_tag, fill_set}     = fill_line;

  logic [1:0] way_hit;
  for (genvar w = 0; w < 2; w++) begin : g_way
    assign way_hit[w] = valid_q[w][lookup_set] && (tag_q[w][lookup_set] == lookup_tag);
  end
  assign lookup_hit = |way_hit;

  // Victim: an invalid way first (way 0 before way 1), otherwise the LRU way.
  logic victim_way;
  always_comb begin
    if      (!valid_q[0][fill_set]) victim_way = 1'b0;
    else if (!valid_q[1][fill_set]) victim_way = 1'b1;
    else                            victim_way = lru_way_q[fill_set];
  end
  assign victim_valid = valid_q[victim_way][fill_set];
  assign victim_line  = {tag_q[victim_way][fill_set], fill_set};

  always_ff @(posedge clk) begin
    if (rst || clear) begin
      valid_q[0] <= '0;
      valid_q[1] <= '0;
      lru_way_q  <= '0;
    end else begin
      // touch and fill never coincide in M1 (blocking cache, asserted in cache_core).
      if (touch) lru_way_q[lookup_set] <= way_hit[0];   // hit way 0 -> way 1 is LRU
      if (fill) begin
        valid_q[victim_way][fill_set] <= 1'b1;
        lru_way_q[fill_set]           <= !victim_way;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (fill) tag_q[victim_way][fill_set] <= fill_tag;
  end

`ifndef SYNTHESIS
  a_one_way: assert property (@(posedge clk) disable iff (rst) touch |-> $onehot(way_hit))
    else $fatal(1, "cache_tags: line present in both ways, or touch without a hit");
`endif

endmodule
