`default_nettype none

// Blink the three on-card LEDs of the Inspur YPCB-00338 (xc7k480t-ffg1156-2).
// 50 MHz clock on AA28 -> top 3 bits of a 26-bit counter drive the LEDs:
//   led[0] = counter[23]  ~3 Hz    (fastest)
//   led[1] = counter[24]  ~1.5 Hz
//   led[2] = counter[25]  ~0.75 Hz (slowest)

module blink (
    input  wire       clk_50,
    output wire [2:0] led
);
    reg [25:0] counter = 26'd0;

    always @(posedge clk_50) counter <= counter + 1'b1;

    assign led = counter[25:23];
endmodule
