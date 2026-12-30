// Self-checking directed and random tests for the M1 cache.
//
// Stimulus changes at the falling clock edge. The monitor samples at the rising edge that
// ends each cycle and compares every DUT output with a cycle-accurate model. The directed
// tests additionally check literal cycle numbers, independently of that model.
//
// Plusargs: +seed=N       seed of the random test
//           +mem_lat=N    memory latency, default MEM_LAT
module tb_m1_cache;
  import cache_pkg::*;

  parameter int unsigned MEM_LAT      = 32;
  parameter int unsigned CNT_W        = 32;

  localparam int unsigned SETS = 32;
  int LAT = int'(MEM_LAT);                   // latency in use
  typedef logic [LINE_ADDR_W-1:0] line_t;

  // ------------------------------------------------------------------ DUT and memory
  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst = 1'b1, mem_rst_only_cache = 1'b0;
  logic        req_valid = 0, req_ready, req_we = 0;
  logic [31:0] req_addr = 0;
  logic [1:0]  req_stream = 0;
  logic        resp_valid, resp_hit;
  logic        mem_req_valid, mem_req_ready, mem_req_we, mem_resp_valid;
  logic [0:0]  mem_req_id, mem_resp_id;
  line_t       mem_req_line, mem_resp_line;
  logic        flush_req = 0, flush_done;
  logic        fill_valid, fill_is_prefetch, evict_valid, evict_marker;
  line_t       fill_line, evict_line;
  logic [NUM_CNT-1:0][CNT_W-1:0] cnt_live, cnt_snap;
  logic        err_bad_resp_id, err_stale_resp, err_resp_line_mismatch;

  logic        mm_valid;
  logic [0:0]  mm_id;
  line_t       mm_line;
  logic        mem_stall = 0;
  logic        inj_valid = 0;               // replaces the memory response for one cycle
  logic [0:0]  inj_id = 0;
  line_t       inj_line = 0;

  assign mem_resp_valid = inj_valid || mm_valid;
  assign mem_resp_id    = inj_valid ? inj_id   : mm_id;
  assign mem_resp_line  = inj_valid ? inj_line : mm_line;

  // FATAL_ON_ERR = 0: the monitor checks the error flags instead.
  cache_subsystem #(.CNT_W(CNT_W), .FATAL_ON_ERR(1'b0)) dut (.*);

  mem_model #(.MEM_LAT(MEM_LAT)) mem (
    .clk, .rst(rst && !mem_rst_only_cache), .stall(mem_stall),
    .req_valid(mem_req_valid), .req_ready(mem_req_ready), .req_id(mem_req_id),
    .req_line(mem_req_line),
    .resp_valid(mm_valid), .resp_id(mm_id), .resp_line(mm_line)
  );

  // ------------------------------------------------------------------ checking helpers
  int    n_checks = 0, n_errors = 0;
  string test_name = "startup";
  int    g = 0;                              // global cycle number

  function automatic void check(input logic ok, input string what);
    n_checks++;
    if (!ok) begin
      n_errors++;
      if (n_errors <= 20) $display("FAIL [%s] cycle %0d: %s", test_name, g, what);
    end
  endfunction

  function automatic void check_eq(input int got, input int want, input string what);
    check(got == want, $sformatf("%s: got %0d, want %0d", what, got, want));
  endfunction

  // ------------------------------------------------------------------ reference model
  line_t m_line [SETS][2];                   // entry 0 = LRU, last valid entry = MRU
  int    m_n [SETS];
  int    m_trk = 0;                          // 0 FREE, 1 RESERVED, 2 ISSUED
  line_t m_trk_line = 0;
  int    m_resp_at = 0;
  logic  m_resp = 0, m_resp_hit = 0;         // demand response expected in this cycle
  logic  m_fl_active = 0, m_fl_armed = 1, m_fl_done = 0;
  logic  m_e_id = 0, m_e_stale = 0, m_e_line = 0;
  longint m_cnt [NUM_CNT], m_snap [NUM_CNT];

  // Event logs used by the directed tests (cycle numbers).
  int   log_a [$], log_m [$], log_r [$], log_c [$], log_flush [$];
  logic log_hit [$];
  int   n_proto_viol = 0;
  logic p_waiting = 0, p_we = 0;
  logic [31:0] p_addr = 0;
  logic [1:0]  p_stream = 0;

  function automatic void clear_model();
    for (int s = 0; s < int'(SETS); s++) m_n[s] = 0;
  endfunction

  function automatic void clear_logs();
    log_a.delete(); log_m.delete(); log_r.delete(); log_c.delete();
    log_hit.delete(); log_flush.delete();
  endfunction

  function automatic int find(input line_t l);   // position in the set, -1 if absent
    int s = int'(l[4:0]);
    for (int i = 0; i < m_n[s]; i++) if (m_line[s][i] == l) return i;
    return -1;
  endfunction

  function automatic logic cnt_ok(input logic [CNT_W-1:0] got, input longint want);
    longint max = (64'd1 << CNT_W) - 1;
    return 64'(got) == ((want > max) ? max : want);
  endfunction

  always @(posedge clk) begin : monitor
    logic  x_ready, x_fill, x_evict, x_clear, acc, m_hit, resp_ok, n_resp, n_resp_hit;
    line_t l, x_evict_line;
    int    s;

    // Driver rule: a waiting request and its payload stay stable.
    if (p_waiting && !rst && !(req_valid && req_addr == p_addr && req_we == p_we
                               && req_stream == p_stream)) n_proto_viol++;
    p_waiting = !rst && req_valid && !req_ready;
    p_addr = req_addr; p_we = req_we; p_stream = req_stream;

    // Constant in M1.
    check(!fill_is_prefetch && !evict_marker && !mem_req_we && mem_req_id == 0, "M1 constants");

    if (rst) begin
      check(!req_ready && !resp_valid && !mem_req_valid && !flush_done && !fill_valid
            && !evict_valid, "outputs are 0 during reset");
      if (m_trk != 0 || m_resp) void'(log_a.pop_back());   // this demand is discarded
      clear_model();
      m_trk = 0; m_resp = 0; m_fl_active = 0; m_fl_armed = 1; m_fl_done = 0;
      m_e_id = 0; m_e_stale = 0; m_e_line = 0;
      for (int i = 0; i < int'(NUM_CNT); i++) begin m_cnt[i] = 0; m_snap[i] = 0; end
    end else begin
      // ---- expected outputs from the state at the start of the cycle
      x_ready = (m_trk == 0) && !m_fl_active;
      check(req_ready == x_ready, $sformatf("req_ready=%b", req_ready));
      check(int'(dut.u_core.u_tracker.state_q) == m_trk, "tracker state");
      check(mem_req_valid == (m_trk == 1), "mem_req_valid");
      if (m_trk == 1) check(mem_req_line == m_trk_line, "mem_req_line");
      check(resp_valid == m_resp, $sformatf("resp_valid=%b", resp_valid));
      check(resp_hit == (m_resp && m_resp_hit), $sformatf("resp_hit=%b", resp_hit));
      check(flush_done == m_fl_done, "flush_done");
      check(err_bad_resp_id == m_e_id && err_stale_resp == m_e_stale
            && err_resp_line_mismatch == m_e_line, "error flags");
      for (int i = 0; i < int'(NUM_CNT); i++)
        check(cnt_ok(cnt_live[i], m_cnt[i]) && cnt_ok(cnt_snap[i], m_snap[i]),
              $sformatf("counter %0d: live=%0d snap=%0d", i, cnt_live[i], cnt_snap[i]));

      // ---- memory response
      resp_ok = 0;
      if (mem_resp_valid) begin
        if      (mem_resp_id != 0)            m_e_id = 1;
        else if (m_trk != 2)                  m_e_stale = 1;
        else if (mem_resp_line != m_trk_line) m_e_line = 1;
        else                                  resp_ok = 1;
      end
      x_fill = (m_trk == 2) && (g == m_resp_at);
      check(resp_ok == x_fill, "memory answers after exactly MEM_LAT cycles");
      s = int'(m_trk_line[4:0]);
      x_evict = x_fill && (m_n[s] == 2);
      x_evict_line = m_line[s][0];
      check(fill_valid == x_fill, "fill_valid");
      check(evict_valid == x_evict, "evict_valid");
      if (x_fill)  check(fill_line == m_trk_line, "fill_line");
      if (x_evict) check(evict_line == x_evict_line, "evict_line");

      // ---- next state
      n_resp = 0; n_resp_hit = 0;
      x_clear = m_fl_active && !m_fl_done && (m_trk == 0);
      acc = req_valid && x_ready;

      if (resp_valid) begin log_c.push_back(g); log_hit.push_back(resp_hit); end
      if (flush_done) log_flush.push_back(g);
      if (x_clear) for (int i = 0; i < int'(NUM_CNT); i++) m_snap[i] = m_cnt[i];

      if (m_trk == 1 && mem_req_ready) begin
        m_trk = 2; m_resp_at = g + LAT; log_m.push_back(g);
      end else if (x_fill) begin
        if (x_evict) begin m_line[s][0] = m_line[s][1]; m_n[s] = 1; m_cnt[CNT_EVICT]++; end
        m_line[s][m_n[s]] = m_trk_line; m_n[s]++;
        m_trk = 0; n_resp = 1; log_r.push_back(g);
      end else if (acc) begin
        l = req_addr[31:6]; s = int'(l[4:0]);
        m_hit = (find(l) >= 0);
        log_a.push_back(g);
        m_cnt[CNT_ACCESS]++;
        if (m_hit) begin
          m_cnt[CNT_HIT]++;
          if (m_n[s] == 2 && find(l) == 0) begin
            m_line[s][0] = m_line[s][1]; m_line[s][1] = l;
          end
          n_resp = 1; n_resp_hit = 1;
        end else begin
          m_cnt[CNT_MISS]++; m_trk = 1; m_trk_line = l;
        end
      end
      if (x_clear) clear_model();
      m_resp = n_resp; m_resp_hit = n_resp_hit;

      if (m_fl_done) begin m_fl_active = 0; m_fl_done = 0; end
      else if (m_fl_active) m_fl_done = x_clear;
      else if (!flush_req) m_fl_armed = 1;
      else if (m_fl_armed) begin m_fl_active = 1; m_fl_armed = 0; end
    end
    g++;
  end

  // ------------------------------------------------------------------ stimulus tasks
  // All tasks start and end just after a falling edge.
  task automatic tick(input int n = 1);
    repeat (n) @(negedge clk);
  endtask

  // Presents one demand and returns after it is accepted; consecutive calls leave no gap.
  task automatic demand(input logic [31:0] addr, input logic we = 1'b0);
    logic ready;
    if (!req_valid) req_stream = addr[7:6];  // else: a request that is already waiting
    req_valid = 1; req_addr = addr; req_we = we;
    ready = 0;
    for (int i = 0; !ready; i++) begin
      ready = req_ready;                     // registered: stays the same until the edge
      tick();
      if (i > 1000) $fatal(1, "watchdog: demand not accepted in test %s", test_name);
    end
    req_valid = 0;
  endtask

  task automatic drain();                    // wait for all responses
    for (int i = 0; log_c.size() < log_a.size(); i++) begin
      tick();
      if (i > 1000) $fatal(1, "watchdog: no response in test %s", test_name);
    end
  endtask

  task automatic access(input logic [31:0] addr, input logic we, input logic want_hit,
                        input string what);
    demand(addr, we);
    drain();
    check(log_hit[$] == want_hit, $sformatf("%s: expected %s", what, want_hit ? "hit" : "miss"));
  endtask

  task automatic do_reset(input int n = 2);
    rst = 1; req_valid = 0; flush_req = 0; mem_stall = 0; inj_valid = 0;
    tick(n);
    rst = 0;
    #1;                                      // let req_ready settle: it depends on rst
    clear_logs();
  endtask

  task automatic inject(input logic id, input line_t l);
    inj_valid = 1; inj_id = id; inj_line = l;
    tick();
    inj_valid = 0;
  endtask

  task automatic start(input string name);
    test_name = name;
    do_reset();
  endtask

  function automatic logic [31:0] mk(input int tag, input int set, input int off = 0);
    return {21'(tag), 5'(set), 6'(off)};
  endfunction

  task automatic check_flags(input logic id, input logic stale, input logic line_mm);
    check(err_bad_resp_id == id && err_stale_resp == stale && err_resp_line_mismatch == line_mm,
          $sformatf("flags id/stale/line = %b%b%b", err_bad_resp_id, err_stale_resp,
                    err_resp_line_mismatch));
  endtask

  // ------------------------------------------------------------------ directed tests
  task automatic t_reset_idle();
    start("reset_idle");
    check(req_ready, "ready in the first cycle after reset");
    for (int s = 0; s < 32; s++) access(mk(5, s), 0, 0, "first access to a set");
    for (int s = 0; s < 32; s++) access(mk(5, s), 0, 1, "second access to a set");
    do_reset(1);                              // one cycle is enough
    check(cnt_live == '0 && cnt_snap == '0, "counters cleared by reset");
    for (int s = 0; s < 32; s++) access(mk(5, s), 0, 0, "access after reset");
  endtask

  task automatic t_miss_then_hit();
    start("miss_then_hit");
    access(mk(1, 3, 0), 0, 0, "cold");
    access(mk(1, 3, 62), 0, 1, "same line, other offset");
    access(32'hFFFF_FFC0, 0, 0, "highest line, cold");
    access(32'hFFFF_FFFF, 0, 1, "highest byte address");
    check_eq(log_m.size(), 2, "one memory request per miss");
  endtask

  task automatic t_miss_timing();
    start("miss_timing");
    demand(mk(1, 0)); drain(); tick(3); demand(mk(1, 0)); drain();
    check_eq(log_m[0] - log_a[0], 1, "miss: acceptance to memory request");
    check_eq(log_r[0] - log_m[0], LAT, "miss: memory request to memory response");
    check_eq(log_c[0] - log_a[0], LAT + 2, "miss latency MEM_LAT + 2");
    check_eq(log_c[1] - log_a[1], 1, "hit latency 1");
    // Memory not ready for 5 cycles: the request waits in RESERVED.
    mem_stall = 1; demand(mk(2, 0));
    check(dut.u_core.u_tracker.state_q == TRK_RESERVED, "RESERVED while memory stalls");
    tick(5); mem_stall = 0; drain();
    check_eq(log_c[2] - log_a[2], LAT + 2 + 5, "miss latency with 5 stall cycles");
  endtask

  task automatic t_back_to_back();
    start("back_to_back");
    for (int s = 0; s < 8; s++) begin demand(mk(1, s)); demand(mk(2, s)); end
    drain(); clear_logs();
    for (int k = 0; k < 4; k++)
      for (int s = 0; s < 8; s++) demand(mk(1 + (k & 1), s), k[1]);
    drain();
    check_eq(log_a.size(), 32, "accepted");
    for (int i = 0; i < 32; i++) begin
      check_eq(log_a[i], log_a[0] + i, "one hit accepted per cycle");
      check_eq(log_c[i], log_a[i] + 1, "one hit answered per cycle");
      check(log_hit[i], "hit");
    end
    // Miss, then the same line waiting: accepted in the response cycle, and it must hit.
    clear_logs();
    demand(mk(9, 20)); demand(mk(9, 20)); demand(mk(10, 20)); demand(mk(9, 20)); drain();
    check_eq(log_a[1], log_c[0], "next demand accepted in the miss response cycle");
    check(!log_hit[0] && log_hit[1] && !log_hit[2] && log_hit[3], "miss, hit, miss, hit");
    check_eq(log_a[2] - log_a[1], 1, "miss accepted right after a hit");
    check_eq(log_a[3], log_c[2], "hit accepted in the next miss response cycle");
  endtask

  task automatic t_read_write();
    start("read_write");
    access(mk(1, 4), 1, 0, "write miss allocates");
    access(mk(1, 4), 0, 1, "read after write miss");
    access(mk(2, 4), 0, 0, "read miss");
    access(mk(1, 4), 1, 1, "write hit");     // makes tag 1 MRU
    access(mk(3, 4), 1, 0, "write miss evicts LRU");
    access(mk(1, 4), 0, 1, "write hit had updated LRU");
    access(mk(2, 4), 0, 0, "tag 2 was evicted");
    check_eq(log_m.size(), 4, "memory requests: misses only");
  endtask

  task automatic t_conflict_lru();
    start("conflict_lru");
    access(mk(1, 7), 0, 0, "A fills an invalid way");
    access(mk(2, 7), 0, 0, "B fills the other invalid way");
    check_eq(int'(m_cnt[CNT_EVICT]), 0, "no eviction while a way is invalid");
    access(mk(3, 7), 0, 0, "C evicts A");
    access(mk(2, 7), 0, 1, "B still cached");
    access(mk(1, 7), 0, 0, "A was evicted; now evicts C");
    access(mk(2, 7), 0, 1, "B still cached");
    access(mk(3, 7), 0, 0, "C was evicted; now evicts A");
    access(mk(2, 7), 0, 1, "B still cached");
    access(mk(1, 8), 0, 0, "neighbouring set, same tag");
    access(mk(2, 7), 0, 1, "set 7 not disturbed by set 8");
    // Tags that differ only in the top bit must not alias.
    access(32'h0000_0000, 0, 0, "line 0");
    access(32'h8000_0000, 0, 0, "address bit 31 is part of the tag");
  endtask

  task automatic t_reset_in_miss();
    // Reset during RESERVED (0), first ISSUED cycle (1), mid-flight, the memory response
    // cycle (LAT) and the demand response cycle (LAT + 1); k = cycles after RESERVED entry.
    int ks [5];
    ks = '{0, 1, (LAT + 1) / 2, LAT, LAT + 1};
    foreach (ks[i]) begin
      start($sformatf("reset_in_miss_%0d", ks[i]));
      access(mk(1, 1), 0, 0, "warm line");
      demand(mk(2, 1));
      tick(ks[i]);
      do_reset(1);
      tick(LAT + 5);
      check_eq(log_c.size() + log_r.size(), 0, "no response or fill after reset");
      check(req_ready, "ready after reset");
      access(mk(2, 1), 0, 0, "aborted line is not cached");
      access(mk(1, 1), 0, 0, "old line is not cached");
      check_eq(log_c[0] - log_a[0], LAT + 2, "normal latency after reset");
    end
  endtask

  task automatic t_flush_idle();
    int t;
    start("flush_idle");
    access(mk(1, 1), 0, 0, "warm"); access(mk(1, 2), 0, 0, "warm"); access(mk(1, 1), 0, 1, "warm");
    tick(3);
    t = g; flush_req = 1;
    check(req_ready, "ready in the flush acceptance cycle");
    tick(); check(!req_ready && !flush_done, "t+1: not ready");
    tick(); check(!req_ready && flush_done, "t+2: done, not ready");
    flush_req = 0;
    tick(); check(req_ready && !flush_done, "t+3: ready again");
    check_eq(log_flush[0] - t, 2, "idle flush takes 2 cycles");
    check(cnt_ok(cnt_snap[CNT_ACCESS], 3) && cnt_ok(cnt_snap[CNT_HIT], 1), "snapshot at flush");
    check(cnt_ok(cnt_live[CNT_ACCESS], 3), "flush keeps the live counters");
    access(mk(1, 1), 0, 0, "after flush"); access(mk(1, 2), 0, 0, "after flush");
  endtask

  task automatic t_flush_in_miss();
    int ks [4];
    ks = '{0, 1, (LAT + 1) / 2, LAT};
    foreach (ks[i]) begin
      start($sformatf("flush_in_miss_%0d", ks[i]));
      access(mk(1, 1), 0, 0, "warm line");
      demand(mk(2, 1));
      tick(ks[i]);
      flush_req = 1; tick(); flush_req = 0;
      drain();
      check_eq(log_c[1] - log_a[1], LAT + 2, "outstanding miss still completes on time");
      check(log_flush.size() == 0, "flush not done before the demand response");
      tick(3);
      check_eq(log_flush.size(), 1, "one flush_done");
      check_eq(log_flush[0], log_c[1] + 1, "done after the response");
      check(cnt_ok(cnt_snap[CNT_MISS], 2), "snapshot includes the outstanding miss");
      access(mk(2, 1), 0, 0, "line filled during the flush is gone");
      access(mk(1, 1), 0, 0, "old line is gone");
    end
  endtask

  task automatic t_flush_with_demand();
    // Demand accepted in the same cycle as the flush: it completes before the clear.
    start("flush_with_demand");
    access(mk(1, 1), 0, 0, "warm");
    flush_req = 1; demand(mk(1, 1)); flush_req = 0;
    drain(); check(log_hit[1], "same-cycle hit completes"); tick(3);
    access(mk(1, 1), 0, 0, "cache empty after flush"); tick();
    flush_req = 1; demand(mk(3, 1)); flush_req = 0;
    drain(); check(!log_hit[3], "same-cycle miss completes"); tick(3);
    check_eq(log_flush.size(), 2, "two flushes");
    access(mk(3, 1), 0, 0, "filled line was cleared");
  endtask

  task automatic t_flush_rearm();
    int f;
    start("flush_rearm");
    flush_req = 1; tick(20);
    check_eq(log_flush.size(), 1, "held request flushes once");
    flush_req = 0; tick(); flush_req = 1; tick(5); flush_req = 0; tick(3);
    check_eq(log_flush.size(), 2, "low for one cycle re-arms");
    // Toggling while a flush is active neither re-arms nor cancels it.
    demand(mk(1, 1)); flush_req = 1; tick(2); flush_req = 0; tick(2); flush_req = 1;
    drain(); tick(6);
    check_eq(log_flush.size(), 3, "toggle during a flush is ignored");
    flush_req = 0; tick(2);
    // Earliest second flush: low in F+1, accepted in F+2, done in F+4.
    flush_req = 1; tick(); flush_req = 0; tick(2);
    f = log_flush[3];
    tick(); flush_req = 1; tick(4); flush_req = 0;
    check_eq(log_flush[4] - f, 4, "second flush accepted at F+2");
    // Reset beats an active flush.
    demand(mk(1, 1)); flush_req = 1; tick(2);
    do_reset(1); tick(LAT + 5);
    check_eq(log_flush.size(), 0, "no flush_done after reset");
    // A demand waiting through a flush is accepted in F+1.
    demand(mk(1, 1)); drain(); flush_req = 1; tick(); flush_req = 0;
    demand(mk(1, 1)); drain();
    check_eq(log_a[1] - log_flush[0], 1, "waiting demand accepted in F+1");
    check(!log_hit[1], "and misses");
  endtask

  task automatic t_tracker_lifecycle();
    int seen [3];
    start("tracker_lifecycle");
    check(dut.u_core.u_tracker.state_q == TRK_FREE, "FREE after reset");
    demand(mk(1, 1));
    seen = '{0, 0, 0};
    for (int i = 0; i < LAT + 1; i++) begin
      seen[int'(dut.u_core.u_tracker.state_q)]++;
      if (i == 0) check(dut.u_core.u_tracker.state_q == TRK_RESERVED, "RESERVED first");
      else        check(dut.u_core.u_tracker.state_q == TRK_ISSUED, "then ISSUED");
      tick();
    end
    check(dut.u_core.u_tracker.state_q == TRK_FREE && resp_valid, "FREE in the response cycle");
    check_eq(seen[1], 1, "RESERVED cycles"); check_eq(seen[2], LAT, "ISSUED cycles");
    drain(); demand(mk(1, 1)); tick();
    check_eq(log_m.size(), 1, "a hit does not use the tracker");
  endtask

  task automatic t_invalid_responses();
    line_t a;
    a = 26'(mk(1, 1) >> 6);
    start("invalid_responses");
    inject(0, a); check_flags(0, 1, 0);        // FREE: stale
    access(mk(1, 1), 0, 0, "stale response installed nothing");
    check_flags(0, 1, 0);                      // sticky
    do_reset(1); check_flags(0, 0, 0);
    inject(1, a); check_flags(1, 0, 0);        // FREE, ID out of range: ID check wins
    access(mk(1, 1), 0, 0, "bad-ID response installed nothing");
    do_reset(1);
    mem_stall = 1; demand(mk(1, 1)); inject(0, a);   // RESERVED: stale although the line matches
    check_flags(0, 1, 0);
    check(dut.u_core.u_tracker.state_q == TRK_RESERVED, "still RESERVED");
    mem_stall = 0; drain(); access(mk(1, 1), 0, 1, "real response completes");
    if (LAT > 4) begin
      do_reset(1);
      demand(mk(1, 1)); tick(); inject(0, a ^ 26'h40);   // ISSUED, wrong line
      check_flags(0, 0, 1);
      check(dut.u_core.u_tracker.state_q == TRK_ISSUED, "still ISSUED");
      inject(1, a);                                       // ISSUED, bad ID, right line
      check_flags(1, 0, 1);
      drain();
      check_eq(log_c[0] - log_a[0], LAT + 2, "real response completes on time");
      access(mk(1, 1), 0, 1, "line installed by the real response");
      access(mk(3, 1), 0, 0, "mismatching line not installed");
    end
  endtask

  // Only the cache is reset; the memory still answers the discarded request. No new demand
  // is issued until that answer has arrived (the testbench owns this quiet period).
  task automatic t_cache_only_reset();
    start("cache_only_reset");
    demand(mk(1, 1)); tick();
    mem_rst_only_cache = 1; do_reset(1); mem_rst_only_cache = 0;
    tick(LAT + 1);
    check_flags(0, LAT > 1, 0);     // LAT = 1: the answer falls into the reset cycle
    check_eq(log_c.size() + log_r.size(), 0, "stale response has no effect");
    access(mk(1, 1), 0, 0, "line is not cached");
  endtask

  task automatic t_protocol_checker();
    int n0;
    start("protocol_checker");
    check_eq(n_proto_viol, 0, "driver kept waiting requests stable in all earlier tests");
    // Break the rule on purpose to show that the checker works.
    n0 = n_proto_viol;
    demand(mk(1, 1));
    req_valid = 1; req_addr = mk(2, 2); tick();
    req_addr = mk(3, 3); tick();
    check_eq(n_proto_viol - n0, 1, "payload change while waiting is detected");
    demand(mk(3, 3)); drain();
    n_proto_viol = n0;
  endtask

  // ------------------------------------------------------------------ random test
  int unsigned rng;
  function automatic int unsigned rnd(input int unsigned n);   // xorshift32, 0..n-1
    rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
    return rng % n;
  endfunction

  task automatic t_random(input int cycles);
    logic taken;
    int   mode;
    int   n_acc, n_hit, n_flush, n_rst;
    n_acc = 0; n_hit = 0; n_flush = 0; n_rst = 0; mode = 0;
    start("random");
    taken = 1;
    for (int i = 0; i < cycles; i++) begin
      if (i % 500 == 0) mode = int'(rnd(3));   // 0 dense, 1 sparse, 2 mixed
      if (taken) begin                         // no request is waiting: choose the next one
        req_valid = (mode == 0) || (rnd(mode == 1 ? 10 : 2) == 0);
        if (rnd(4) != 0) req_addr = mk(int'(rnd(3)), int'(rnd(4)), int'(rnd(64)));
        else             req_addr = mk(int'(rnd(4)) << 18, int'(rnd(32)), int'(rnd(64)));
        req_we = 1'(rnd(2)); req_stream = 2'(rnd(4));
      end
      mem_stall = (mode == 2) && (rnd(3) == 0);
      flush_req = flush_req ? (rnd(4) != 0) : (rnd(400) == 0);
      rst = (rnd(3000) == 0);
      if (rst) n_rst++;
      #1 taken = !req_valid || req_ready || rst;
      tick();
      if (resp_valid) begin n_acc++; if (resp_hit) n_hit++; end
      if (flush_done) n_flush++;
    end
    rst = 0; flush_req = 0; mem_stall = 0;
    #1;
    if (!taken) demand(req_addr, req_we);    // a waiting request may not be withdrawn
    req_valid = 0;
    tick(2 * LAT + 10);
    $display("  random: %0d responses, %0d hits, %0d flushes, %0d resets", n_acc, n_hit, n_flush, n_rst);
    check(n_hit > 1000 && n_acc - n_hit > 1000 && n_flush > 20 && n_rst > 5, "random coverage");
  endtask

  // ------------------------------------------------------------------ main
  initial begin
    if (!$value$plusargs("seed=%d", rng) || rng == 0) rng = 32'd1234;
    void'($value$plusargs("mem_lat=%d", LAT));
    tick(2);
    $display("tb_m1_cache: MEM_LAT=%0d CNT_W=%0d seed=%0d", LAT, CNT_W, rng);
    t_reset_idle();
    t_miss_then_hit();
    t_miss_timing();
    t_back_to_back();
    t_read_write();
    t_conflict_lru();
    t_reset_in_miss();
    t_flush_idle();
    t_flush_in_miss();
    t_flush_with_demand();
    t_flush_rearm();
    t_tracker_lifecycle();
    t_invalid_responses();
    t_cache_only_reset();
    t_protocol_checker();
    t_random((LAT > 32) ? 400000 : 200000);  // long misses need more cycles for coverage
    check_eq(n_proto_viol, 0, "driver kept waiting requests stable");
    if (n_errors != 0) $fatal(1, "FAIL: %0d of %0d checks failed", n_errors, n_checks);
    $display("PASS: %0d checks", n_checks);
    $finish;
  end

endmodule
