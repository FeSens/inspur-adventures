`default_nettype none

// 3-bit counter on the 3 LEDs of YPCB-00338, incrementing every 0.5 s.
// Sequence: 000, 001, 010, 011, 100, 101, 110, 111, 000, ...
//   led[0] -> 1 Hz toggle (period 1 s)
//   led[1] -> 0.5 Hz toggle (period 2 s)
//   led[2] -> 0.25 Hz toggle (period 4 s)
// Full 3-bit cycle = 8 * 0.5 s = 4 s.

module blink (
    input  wire       clk_50,
    output wire [2:0] led
);
    localparam integer TICK_CYCLES = 50_000_000 / 2;   // 0.5 s @ 50 MHz

    reg [24:0] tick_count  = 0;
    reg [2:0]  bit_counter = 0;

    always @(posedge clk_50) begin
        if (tick_count == TICK_CYCLES - 1) begin
            tick_count  <= 0;
            bit_counter <= bit_counter + 1'b1;
        end else begin
            tick_count <= tick_count + 1'b1;
        end
    end

    assign led = bit_counter;
endmodule
