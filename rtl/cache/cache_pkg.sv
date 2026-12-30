// Shared constants and types for the M1 demand-only cache.
// Behaviour and timing are described in docs/M1_CACHE.md.
package cache_pkg;

  localparam int unsigned ADDR_W      = 32;                    // byte address
  localparam int unsigned LINE_BYTES  = 64;
  localparam int unsigned OFFSET_W    = $clog2(LINE_BYTES);    // 6
  localparam int unsigned LINE_ADDR_W = ADDR_W - OFFSET_W;     // 26

  // Transaction tracker entry states.
  typedef enum logic [1:0] {
    TRK_FREE     = 2'd0,   // no transaction
    TRK_RESERVED = 2'd1,   // miss detected, request presented, not yet accepted by memory
    TRK_ISSUED   = 2'd2    // accepted by memory, waiting for the response
  } trk_state_e;

  // Counter indices (cnt_live / cnt_snap buses).
  localparam int unsigned NUM_CNT   = 4;
  localparam int unsigned CNT_ACCESS = 0;
  localparam int unsigned CNT_HIT    = 1;
  localparam int unsigned CNT_MISS   = 2;
  localparam int unsigned CNT_EVICT  = 3;   // valid lines replaced by a fill (not flush clears)

endpackage
