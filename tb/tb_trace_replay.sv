// Replays a Person 1 trace file (<R|W> <stream> <byte_addr> <line>) through the M1 cache.
//
// Closed loop: the next demand is presented +gap cycles after the previous response.
//   +gap=0 : back-to-back, the timing of cache_sim.py
//   +gap=7 : at least 8 cycles between demand acceptances (hit latency 1 + 7)
//
// Plusargs: +trace=FILE  +gap=N  +log=FILE ("<acceptance cycle> <hit>" per access, cycles
//           counted from the first acceptance)  +min_spacing=N (abort if violated)
//           +mem_lat=N (default MEM_LAT)  +neg_resp (inject a stale response: must abort)
module tb_trace_replay;
  import cache_pkg::*;

  parameter int unsigned MEM_LAT = 32;

  logic clk = 1'b0;
  always #5 clk = ~clk;
  int g = 0;
  always @(posedge clk) g <= g + 1;

  logic        rst = 1, req_valid = 0, req_ready, req_we = 0, resp_valid, resp_hit;
  logic [31:0] req_addr = 0;
  logic [1:0]  req_stream = 0;
  logic        mem_req_valid, mem_req_ready, mem_req_we, mem_resp_valid;
  logic [0:0]  mem_req_id, mem_resp_id;
  logic [LINE_ADDR_W-1:0] mem_req_line, mem_resp_line, fill_line, evict_line;
  logic        flush_req = 0, flush_done, fill_valid, fill_is_prefetch, evict_valid, evict_marker;
  logic [NUM_CNT-1:0][31:0] cnt_live, cnt_snap;
  logic        err_bad_resp_id, err_stale_resp, err_resp_line_mismatch;

  // The cache keeps its default FATAL_ON_ERR = 1: any invalid memory response stops the run.
  logic neg_resp = 0, mm_valid;
  assign mem_resp_valid = mm_valid || neg_resp;

  cache_subsystem dut (.*);
  mem_model #(.MEM_LAT(MEM_LAT)) mem (
    .clk, .rst, .stall(1'b0),
    .req_valid(mem_req_valid), .req_ready(mem_req_ready), .req_id(mem_req_id),
    .req_line(mem_req_line),
    .resp_valid(mm_valid), .resp_id(mem_resp_id), .resp_line(mem_resp_line)
  );

  string trace_file, log_file, text, op;
  int    fd, lfd, gap, min_spacing, stream, line, n, hits, a0, a, prev_a, c, spacing;
  logic [31:0] addr;
  logic  ready;

  initial begin
    if (!$value$plusargs("trace=%s", trace_file)) $fatal(1, "missing +trace=FILE");
    if (!$value$plusargs("gap=%d", gap)) gap = 0;
    if (!$value$plusargs("min_spacing=%d", min_spacing)) min_spacing = 0;
    fd = $fopen(trace_file, "r");
    if (fd == 0) $fatal(1, "cannot open %s", trace_file);
    lfd = 0;
    if ($value$plusargs("log=%s", log_file)) begin
      lfd = $fopen(log_file, "w");
      if (lfd == 0) $fatal(1, "cannot open %s", log_file);
    end

    n = 0; hits = 0; a0 = 0; prev_a = 0; c = 0; spacing = 0;
    repeat (2) @(negedge clk);
    rst = 0;
    @(negedge clk);
    if ($test$plusargs("neg_resp")) begin
      neg_resp = 1;
      @(negedge clk);
      neg_resp = 0;
    end

    while ($fgets(text, fd) != 0) begin
      if (text.len() < 2 || text.getc(0) == "#") continue;
      if ($sscanf(text, "%s %d 0x%h %d", op, stream, addr, line) != 4
          || (op != "R" && op != "W") || line != int'(addr >> 6))
        $fatal(1, "bad trace record: %s", text);

      req_valid = 1; req_addr = addr; req_we = (op == "W"); req_stream = 2'(stream);
      do begin
        ready = req_ready; a = g;
        @(negedge clk);
      end while (!ready);
      req_valid = 0;
      while (!resp_valid) @(negedge clk);
      c = g;

      if (n == 0) a0 = a;
      else begin
        if (spacing == 0 || a - prev_a < spacing) spacing = a - prev_a;
        if (a - prev_a < min_spacing)
          $fatal(1, "demand spacing %0d is below %0d at access %0d", a - prev_a, min_spacing, n);
      end
      prev_a = a;
      n++;
      if (resp_hit) hits++;
      if (lfd != 0) $fdisplay(lfd, "%0d %0d", a - a0, resp_hit);
      repeat (gap) @(negedge clk);
    end

    // End of pass: flush, then the snapshot must hold the final counts.
    flush_req = 1;
    while (!flush_done) @(negedge clk);
    flush_req = 0;
    if (cnt_snap[CNT_ACCESS] != n || cnt_snap[CNT_HIT] != hits || cnt_snap[CNT_MISS] != n - hits)
      $fatal(1, "counters disagree with the observed responses");
    if (lfd != 0) $fclose(lfd);
    $display("RESULT accesses=%0d hits=%0d misses=%0d cycles=%0d min_spacing=%0d",
             n, hits, n - hits, c - a0, spacing);
    $finish;
  end

endmodule
