// Header decoder and dispatcher (5.3.1 / 5.3.2). Per container:
//   [security check] -> decode -> for each targetID: local sink / forward / enumeration cases
//   -> stream the stored payload to the chosen DLP_RX -> release the buffer.
// Design choices where the spec is open:
//  * A local sink with streamID 0 is always delivered to DLP_RX 0 (OAM, by definition 5.1),
//    with no DemuxTable1 entry needed and no packet-ID check (OAM has its own frame-ID check).
//  * Node-Discover = HeaderType 1, streamID 0, targetID0 0. Self-Announce = HeaderType 1,
//    streamID 0, targetID0 1 (the root, ROOT_NODE_ID).
module rx_hdr_dec
  import dll_pkg::*;
(
  input  logic              clk,
  input  logic              rst_n,
  input  logic [4:0]        node_id,
  input  logic              is_root,
  input  logic              sec_enabled,
  // captured container
  input  logic              cont_avail,
  input  logic [9:0]        cont_len,
  input  logic              cont_err,
  input  logic [47:0]       cont_hdr,
  output logic [9:0]        rd_addr,
  input  logic [7:0]        rd_data,
  output logic              cont_release,
  // security shim
  output logic              sec_req,
  input  logic              sec_rsp_valid,
  input  logic              sec_rsp_ok,
  // demux lookups
  output logic [4:0]        dm_sender,
  output logic [5:0]        dm_stream,
  output logic [4:0]        dm_q,
  output logic [4:0]        dm_t1,
  output logic [4:0]        dm_t2,
  output logic [4:0]        dm_t3,
  input  logic [N_DLP-1:0]  dm_d1_match,
  input  logic              dm_d2_hit,
  input  logic [5:0]        dm_d2_id,
  input  logic              dm_nd_any,
  input  logic              dm_pick_v,
  input  logic [5:0]        dm_pick_id,
  input  logic [N_DLP-1:0]  rx_is_fwd,
  // packet ID check
  output logic [4:0]        pc_pid,
  output logic [5:0]        rx_pid_rd_id,
  input  logic [1:0]        pc_stat,
  input  logic [7:0]        pc_new,
  input  logic              pc_upd,
  output logic              rx_pid_wr,
  output logic [5:0]        rx_pid_wr_id,
  output logic [7:0]        rx_pid_wr_val,
  // DLP_RX shared bus
  output logic              dlp_rx_start,
  output logic [5:0]        dlp_rx_id,
  output rx_kind_e          dlp_rx_kind,
  output logic [47:0]       dlp_rx_hdr,
  output logic [2:0]        dlp_rx_hlen,
  output logic [9:0]        dlp_rx_len,
  output dll_stat_e         dlp_rx_dstat,
  output logic              dlp_rx_pstat,
  output logic              dlp_rx_valid,
  output logic [7:0]        dlp_rx_data,
  output logic              dlp_rx_last,
  // error events
  output logic              ev_undec,
  output logic              ev_dup,
  output logic              ev_miss,
  output logic              ev_d1miss,
  output logic              ev_d2miss
);
  typedef enum logic [3:0] { R_IDLE, R_SEC_REQ, R_SEC_WAIT, R_DECODE, R_TGT, R_LPICK, R_START,
                             R_STREAM, R_DONE } st_e;
  st_e st;

  // ---------------- header fields ----------------
  logic        h_ext;
  logic [4:0]  h_sender, h_t [4];
  logic [5:0]  h_stream;
  logic [4:0]  h_pkt;
  logic [2:0]  h_hlen;
  logic [2:0]  n_t;
  logic        is_nd, is_sa;
  always_comb begin
    h_ext    = cont_hdr[0];
    h_sender = cont_hdr[6:2];
    h_stream = {cont_hdr[12:8], cont_hdr[7]};
    h_t[0]   = {cont_hdr[17:16], cont_hdr[15:13]};
    h_t[1]   = h_ext ? cont_hdr[37:33] : 5'd0;
    h_t[2]   = h_ext ? {cont_hdr[42:40], cont_hdr[39:38]} : 5'd0;
    h_t[3]   = h_ext ? cont_hdr[47:43] : 5'd0;
    h_pkt    = cont_hdr[22:18];
    h_hlen   = h_ext ? 3'd6 : 3'd4;
    n_t      = h_ext ? 3'd4 : 3'd1;
    is_nd    = h_ext && (h_stream == 6'd0) && (h_t[0] == 5'd0);
    is_sa    = h_ext && (h_stream == 6'd0) && (h_t[0] == ROOT_NODE_ID);
  end
  assign dm_sender = h_sender;
  assign dm_stream = h_stream;
  assign dm_t1 = h_t[1];
  assign dm_t2 = h_t[2];
  assign dm_t3 = h_t[3];

  // ---------------- loop state ----------------
  logic [2:0]  k;
  logic [N_DLP-1:0] rem;
  logic        skip_local, acted;
  logic [5:0]  cur_id;
  rx_kind_e    cur_kind;
  dll_stat_e   cur_dstat;
  logic [9:0]  idx, plen;

  assign dm_q = h_t[k[1:0]];

  // lowest set bit of `rem`
  logic [5:0] pick_idx;
  logic       pick_v;
  always_comb begin
    pick_v = 1'b0; pick_idx = 6'd0;
    for (int i = N_DLP - 1; i >= 0; i--)
      if (rem[i]) begin pick_v = 1'b1; pick_idx = 6'(i); end
  end
  assign rx_pid_rd_id = pick_idx;
  assign pc_pid       = h_pkt;

  // ---------------- outputs derived from state ----------------
  assign sec_req      = (st == R_SEC_REQ);
  assign cont_release = (st == R_DONE);
  assign dlp_rx_start = (st == R_START);
  assign dlp_rx_id    = cur_id;
  assign dlp_rx_kind  = cur_kind;
  assign dlp_rx_hdr   = cont_hdr;
  assign dlp_rx_hlen  = h_hlen;
  assign dlp_rx_len   = plen;
  assign dlp_rx_dstat = cur_dstat;
  assign dlp_rx_pstat = cont_err;
  assign dlp_rx_valid = (st == R_STREAM);
  assign dlp_rx_data  = rd_data;
  assign dlp_rx_last  = (st == R_STREAM) && (idx + 10'd1 == plen);
  assign rd_addr      = {7'd0, h_hlen} + idx;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= R_IDLE; k <= '0; rem <= '0; skip_local <= 1'b0; acted <= 1'b0; cur_id <= '0;
      cur_kind <= RK_DATA; cur_dstat <= ST_GOOD; idx <= '0; plen <= '0;
      rx_pid_wr <= 1'b0; rx_pid_wr_id <= '0; rx_pid_wr_val <= '0;
      ev_undec <= 1'b0; ev_dup <= 1'b0; ev_miss <= 1'b0; ev_d1miss <= 1'b0; ev_d2miss <= 1'b0;
    end else begin
      rx_pid_wr <= 1'b0;
      ev_undec <= 1'b0; ev_dup <= 1'b0; ev_miss <= 1'b0; ev_d1miss <= 1'b0; ev_d2miss <= 1'b0;
      case (st)
        R_IDLE: if (cont_avail) st <= sec_enabled ? R_SEC_REQ : R_DECODE;
        R_SEC_REQ: st <= R_SEC_WAIT;
        R_SEC_WAIT: if (sec_rsp_valid) st <= sec_rsp_ok ? R_DECODE : R_DONE;   // 6.3.2.5: drop
        R_DECODE: begin
          k <= '0; acted <= 1'b0; skip_local <= 1'b0; rem <= '0;
          if (cont_len < 10'(h_hlen)) begin
            ev_undec <= 1'b1; st <= R_DONE;
          end else if (is_nd && node_id == 5'd0) begin                 // 5.3.2.3
            cur_id <= 6'd0; cur_kind <= RK_OAM; cur_dstat <= ST_GOOD; k <= 3'd4; acted <= 1'b1; st <= R_START;
          end else if (is_nd) begin
            if (!dm_nd_any && dm_pick_v) begin                          // 5.3.2.4
              cur_id <= dm_pick_id; cur_kind <= RK_FWD; cur_dstat <= ST_GOOD; k <= 3'd4; acted <= 1'b1; st <= R_START;
            end else if (dm_nd_any) begin
              skip_local <= 1'b1; st <= R_TGT;
            end else begin
              ev_undec <= 1'b1; st <= R_DONE;
            end
          end else if (is_sa && is_root) begin                          // 5.3.2.5
            cur_id <= 6'd0; cur_kind <= RK_OAM; cur_dstat <= ST_GOOD; k <= 3'd4; acted <= 1'b1; st <= R_START;
          end else if (is_sa) begin                                     // 5.3.2.6
            skip_local <= 1'b1; st <= R_TGT;
          end else begin
            st <= R_TGT;
          end
          plen <= cont_len - 10'(h_hlen);
          idx  <= '0;
        end
        R_TGT: begin
          if (k >= n_t) begin
            if (!acted) ev_undec <= 1'b1;
            st <= R_DONE;
          end else if (dm_q == 5'd0) begin
            k <= k + 3'd1;
          end else if (dm_q == node_id && node_id != 5'd0) begin
            k <= k + 3'd1;
            if (!skip_local) begin
              acted <= 1'b1;
              if (h_stream == 6'd0) begin                               // local OAM stream
                cur_id <= 6'd0; cur_kind <= RK_OAM; cur_dstat <= ST_GOOD; st <= R_START;
              end else if (dm_d1_match == '0) begin
                ev_d1miss <= 1'b1;                                      // not in DemuxTable1
              end else begin
                rem <= dm_d1_match; st <= R_LPICK;
              end
            end
          end else begin                                                // forward case
            k <= k + 3'd1; acted <= 1'b1;
            if (dm_d2_hit) begin
              cur_id <= dm_d2_id; cur_kind <= RK_FWD; cur_dstat <= ST_GOOD; st <= R_START;
            end else begin
              ev_d2miss <= 1'b1;                                        // not in DemuxTable2
            end
          end
        end
        R_LPICK: begin
          if (!pick_v) st <= R_TGT;
          else begin
            cur_id <= pick_idx;
            rem[pick_idx] <= 1'b0;
            if (pick_idx == 6'd0) begin
              cur_kind <= RK_OAM; cur_dstat <= ST_GOOD;
            end else if (rx_is_fwd[pick_idx]) begin
              cur_kind <= RK_FWD; cur_dstat <= ST_GOOD;
            end else begin
              cur_kind <= RK_DATA; cur_dstat <= dll_stat_e'(pc_stat);
              if (pc_upd) begin rx_pid_wr <= 1'b1; rx_pid_wr_id <= pick_idx; rx_pid_wr_val <= pc_new; end
              if (pc_stat == 2'd1) ev_dup  <= 1'b1;
              if (pc_stat == 2'd2) ev_miss <= 1'b1;
            end
            st <= R_START;
          end
        end
        R_START: begin
          idx <= '0;
          if (plen == 10'd0) st <= (rem != '0) ? R_LPICK : R_TGT;
          else st <= R_STREAM;
        end
        R_STREAM: begin
          if (idx + 10'd1 == plen) begin
            idx <= '0;
            st <= (rem != '0) ? R_LPICK : R_TGT;
          end else idx <= idx + 10'd1;
        end
        R_DONE: st <= R_IDLE;
        default: st <= R_IDLE;
      endcase
    end
  end
endmodule
