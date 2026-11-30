// tb_vga_sync.v - checks 640x480@60 timing: 800 clocks/line, 525 lines/frame,
// 96-clock hsync, 2-line vsync, one frame_tick per frame.
module tb_vga_sync;
    reg clk = 0;
    always #20 clk = ~clk;   // 25 MHz

    wire [9:0] x, y;
    wire hs, vs, von, tick;
    vga_sync dut (.clk(clk), .x(x), .y(y), .hsync(hs), .vsync(vs),
                  .video_on(von), .frame_tick(tick));

    integer cyc = 0, last_tick = -1, frame_len = 0, ticks = 0;
    integer hs_low = 0, hs_falls = 0, vs_low = 0, vis = 0, errors = 0;
    reg hs_d = 1;

    always @(posedge clk) begin
        cyc <= cyc + 1;
        hs_d <= hs;
        if (hs_d && !hs) hs_falls <= hs_falls + 1;
        if (ticks == 1) begin           // measure during the 2nd frame
            if (!hs)  hs_low <= hs_low + 1;
            if (!vs)  vs_low <= vs_low + 1;
            if (von)  vis    <= vis + 1;
        end
        if (tick) begin
            if (last_tick >= 0) frame_len = cyc - last_tick;
            last_tick = cyc;
            ticks = ticks + 1;
            if (ticks == 1) hs_falls = 0;
        end
    end

    initial begin
        wait (ticks == 2);
        if (frame_len !== 800*525) begin $display("FAIL frame length %0d", frame_len); errors = errors + 1; end
        if (hs_falls  !== 525)     begin $display("FAIL hsync pulses/frame %0d", hs_falls); errors = errors + 1; end
        if (hs_low    !== 96*525)  begin $display("FAIL hsync low clocks %0d", hs_low); errors = errors + 1; end
        if (vs_low    !== 2*800)   begin $display("FAIL vsync low clocks %0d", vs_low); errors = errors + 1; end
        if (vis       !== 640*480) begin $display("FAIL visible pixels %0d", vis); errors = errors + 1; end
        if (errors == 0) $display("PASS tb_vga_sync");
        $finish;
    end
endmodule
