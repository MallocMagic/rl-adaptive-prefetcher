// lfsr16.sv - 16-bit LFSR for exploration (RL spec v0.1, Section 11).
// Matches python/rl/lfsr.py: shift right, new top bit = s[0]^s[2]^s[3]^s[5].
// Steps once per clock while 'advance' is 1, otherwise holds its value.
module lfsr16 #(
    parameter logic [15:0] SEED = 16'hACE1
) (
    input  logic        clk,
    input  logic        rst,       // synchronous, active high: loads SEED
    input  logic        advance,   // 1 = take one step (one per event)
    output logic [15:0] value
);

    logic new_bit;
    assign new_bit = value[0] ^ value[2] ^ value[3] ^ value[5];

    always_ff @(posedge clk) begin
        if (rst)
            value <= SEED;
        else if (advance)
            value <= {new_bit, value[15:1]};
    end

endmodule
