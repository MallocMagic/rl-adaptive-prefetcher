// tb_lfsr16.sv - checks lfsr16 against 1024 values from the Python model.
// Run from this folder so that lfsr_golden.hex is found.
`timescale 1ns/1ps
module tb_lfsr16;
    localparam int N = 1024;

    logic clk = 0, rst = 1, advance = 0;
    logic [15:0] value;
    logic [15:0] golden [0:N-1];
    int errors = 0;

    lfsr16 dut (.clk(clk), .rst(rst), .advance(advance), .value(value));
    always #5 clk = ~clk;

    task check(input logic [15:0] expected, input string what, input int i);
        if (value !== expected) begin
            errors++;
            if (errors <= 10)
                $display("ERROR %s, index %0d: got %h, expected %h", what, i, value, expected);
        end
    endtask

    initial begin
        for (int i = 0; i < N; i++) golden[i] = 'x;
        $readmemh("lfsr_golden.hex", golden);

        // 1. Reset loads the seed. Inputs change on the falling edge.
        repeat (2) @(negedge clk);
        check(16'hACE1, "seed after reset", 0);

        // 2. Each step matches Python, and the value holds while advance = 0.
        rst = 0;
        for (int i = 0; i < N; i++) begin
            advance = 1;
            @(negedge clk);
            check(golden[i], "step", i);
            if (i % 7 == 0) begin
                advance = 0;
                repeat (2) @(negedge clk);
                check(golden[i], "hold", i);
            end
        end

        // 3. Reset wins over advance.
        advance = 1;
        rst = 1;
        @(negedge clk);
        check(16'hACE1, "reset during run", 0);

        if (errors == 0) $display("PASS: lfsr16 matches all %0d Python values", N);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
