`default_nettype none

// 3-LED blink on YPCB-00338 (xc7k480t) — periods 1 s, 2 s, 3 s.
// 50 MHz clock on AA28, LEDs P30/M30/N30.
//
// Each LED has its own counter that toggles when it hits half its
// period, giving exact 1/2/3-second on-off-on cycles (not the
// power-of-two approximations from a shared counter).

module blink (
    input  wire       clk_50,
    output wire [2:0] led
);
    localparam integer CLK_HZ      = 50_000_000;
    localparam integer HALF_PERIOD_1S = CLK_HZ / 2;       // 25_000_000
    localparam integer HALF_PERIOD_2S = CLK_HZ;           // 50_000_000
    localparam integer HALF_PERIOD_3S = (CLK_HZ * 3) / 2; // 75_000_000

    reg [24:0] c0 = 0;
    reg [25:0] c1 = 0;
    reg [26:0] c2 = 0;
    reg        l0 = 0, l1 = 0, l2 = 0;

    always @(posedge clk_50) begin
        if (c0 == HALF_PERIOD_1S - 1) begin c0 <= 0; l0 <= ~l0; end
        else                              c0 <= c0 + 1'b1;
    end
    always @(posedge clk_50) begin
        if (c1 == HALF_PERIOD_2S - 1) begin c1 <= 0; l1 <= ~l1; end
        else                              c1 <= c1 + 1'b1;
    end
    always @(posedge clk_50) begin
        if (c2 == HALF_PERIOD_3S - 1) begin c2 <= 0; l2 <= ~l2; end
        else                              c2 <= c2 + 1'b1;
    end

    assign led = {l2, l1, l0};   // led[0]=1s, led[1]=2s, led[2]=3s
endmodule
