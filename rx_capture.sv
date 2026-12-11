// Container capture (5.3.1). Two ping-pong buffers so the next container can arrive while the
// previous one is still being decoded and delivered. Two sources: PLP_RX and the FoFa local
// OAM path (DLP_TX.oamFrameLocal); PLP_RX has priority when both are idle at the start.
module rx_capture
  import dll_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  // PLP_RX
  input  logic        plp_rx_valid,
  input  logic [7:0]  plp_rx_data,
  input  logic        plp_rx_last,
  input  logic        plp_rx_err,
  // local container from the Forwarding Fabric (flow controlled)
  input  logic        loc_valid,
  input  logic [7:0]  loc_data,
  input  logic        loc_last,
  input  logic        loc_err,
  output logic        loc_ready,
  // oldest captured container
  output logic        cont_avail,
  output logic [9:0]  cont_len,
  output logic        cont_err,
  output logic [47:0] cont_hdr,
  input  logic [9:0]  rd_addr,
  output logic [7:0]  rd_data,
  input  logic        cont_release,
  // status pulses
  output logic        err_overrun,     // container dropped: both buffers full
  output logic        err_conflict     // PLP_RX bytes dropped while a local container was being written
);
  logic [7:0]  mem [2][MAX_CONT];
  logic [9:0]  len_q [2];
  logic        err_q [2];
  logic [47:0] hdr_q [2];
  logic        wb, rb;
  logic [1:0]  count;
  logic        active, src_loc, dropping;
  logic [9:0]  wcnt;
  logic        acc_err;

  assign cont_avail = (count != 2'd0);
  assign cont_len   = len_q[rb];
  assign cont_err   = err_q[rb];
  assign cont_hdr   = hdr_q[rb];
  assign rd_data    = mem[rb][rd_addr];
  assign loc_ready  = (active && src_loc) || (!active && !plp_rx_valid && count < 2'd2);

  logic in_valid, in_last, in_err;
  logic [7:0] in_data;
  logic from_loc;
  always_comb begin
    from_loc = (active && src_loc) || (!active && !plp_rx_valid && loc_valid && loc_ready);
    if (from_loc) begin
      in_valid = loc_valid; in_data = loc_data; in_last = loc_last; in_err = loc_err;
    end else begin
      in_valid = plp_rx_valid; in_data = plp_rx_data; in_last = plp_rx_last; in_err = plp_rx_err;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wb <= 1'b0; rb <= 1'b0; count <= '0; active <= 1'b0; src_loc <= 1'b0; dropping <= 1'b0;
      wcnt <= '0; acc_err <= 1'b0; err_overrun <= 1'b0; err_conflict <= 1'b0;
      for (int i = 0; i < 2; i++) begin len_q[i] <= '0; err_q[i] <= 1'b0; hdr_q[i] <= '0; end
    end else begin
      err_overrun  <= 1'b0;
      err_conflict <= 1'b0;
      if (cont_release && count != 2'd0) begin
        rb <= ~rb;
        count <= count - 2'd1;
      end
      if (active && src_loc && plp_rx_valid) err_conflict <= 1'b1;
      if (in_valid) begin
        if (!active && !dropping) begin
          if (count == 2'd2 && !cont_release) begin
            // no free buffer: drop this container
            err_overrun <= 1'b1;
            if (!in_last) dropping <= 1'b1;
          end else begin
            mem[wb][0] <= in_data; hdr_q[wb] <= {40'd0, in_data};
            wcnt <= 10'd1; acc_err <= in_err; src_loc <= from_loc;
            if (in_last) begin
              len_q[wb] <= 10'd1; err_q[wb] <= in_err; wb <= ~wb;
              count <= count + 2'd1 - ((cont_release && count != 2'd0) ? 2'd1 : 2'd0);
            end else active <= 1'b1;
          end
        end else if (dropping) begin
          if (in_last) dropping <= 1'b0;
        end else begin
          if (wcnt < 10'(MAX_CONT)) mem[wb][wcnt] <= in_data;
          if (wcnt < 10'd6) hdr_q[wb][8*wcnt[2:0] +: 8] <= in_data;
          acc_err <= acc_err | in_err;
          if (in_last) begin
            len_q[wb] <= wcnt + 10'd1; err_q[wb] <= acc_err | in_err; wb <= ~wb; active <= 1'b0;
            count <= count + 2'd1 - ((cont_release && count != 2'd0) ? 2'd1 : 2'd0);
          end else begin
            wcnt <= wcnt + 10'd1;
          end
        end
      end
    end
  end
endmodule
