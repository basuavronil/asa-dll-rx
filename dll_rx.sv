// DLL receive chain: capture buffers, header decoder, demux tables, packet ID checker.
module dll_rx
  import dll_pkg::*;
(
  input  logic              clk,
  input  logic              rst_n,
  // PLP_RX
  input  logic              plp_rx_valid,
  input  logic [7:0]        plp_rx_data,
  input  logic              plp_rx_last,
  input  logic              plp_rx_err,
  // local container (Forwarding Fabric oamFrameLocal)
  input  logic              loc_valid,
  input  logic [7:0]        loc_data,
  input  logic              loc_last,
  input  logic              loc_err,
  output logic              loc_ready,
  // configuration and tables
  input  logic [4:0]        node_id,
  input  logic              is_root,
  input  logic              sec_enabled,
  input  logic [10:0]       dmx1_key [N_DLP],
  input  logic [N_DLP-1:0]  dmx1_valid,
  input  logic [5:0]        dmx2_id  [32],
  input  logic [31:0]       dmx2_valid,
  input  logic [1:0]        rx_stype [N_DLP],
  // packet ID counters
  output logic [5:0]        rx_pid_rd_id,
  input  logic [7:0]        rx_pid_rd_val,
  output logic              rx_pid_wr,
  output logic [5:0]        rx_pid_wr_id,
  output logic [7:0]        rx_pid_wr_val,
  // security shim
  output logic              sec_req,
  input  logic              sec_rsp_valid,
  input  logic              sec_rsp_ok,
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
  output logic              ev_d2miss,
  output logic              ev_overrun,
  output logic              ev_conflict
);
  logic        cont_avail, cont_err, cont_release;
  logic [9:0]  cont_len, rd_addr;
  logic [47:0] cont_hdr;
  logic [7:0]  rd_data;

  rx_capture u_cap (
    .clk, .rst_n, .plp_rx_valid, .plp_rx_data, .plp_rx_last, .plp_rx_err,
    .loc_valid, .loc_data, .loc_last, .loc_err, .loc_ready,
    .cont_avail, .cont_len, .cont_err, .cont_hdr, .rd_addr, .rd_data, .cont_release,
    .err_overrun(ev_overrun), .err_conflict(ev_conflict));

  logic [4:0]       dm_sender, dm_q, dm_t1, dm_t2, dm_t3;
  logic [5:0]       dm_stream, dm_d2_id, dm_pick_id;
  logic [N_DLP-1:0] dm_d1_match, rx_is_fwd;
  logic             dm_d2_hit, dm_nd_any, dm_pick_v;
  always_comb for (int i = 0; i < N_DLP; i++) rx_is_fwd[i] = (rx_stype[i] == 2'd2);

  rx_demux u_dmx (
    .sender(dm_sender), .stream(dm_stream), .q_tgt(dm_q), .t1(dm_t1), .t2(dm_t2), .t3(dm_t3),
    .dmx1_key, .dmx1_valid, .dmx2_id, .dmx2_valid, .rx_is_fwd,
    .d1_match(dm_d1_match), .d2_hit(dm_d2_hit), .d2_id(dm_d2_id),
    .nd_any_listed(dm_nd_any), .nd_pick_v(dm_pick_v), .nd_pick_id(dm_pick_id));

  logic [4:0] pc_pid;
  logic [1:0] pc_stat;
  logic [7:0] pc_new;
  logic       pc_upd;
  rx_pkt_chk u_pc (.rx_pid(pc_pid), .full(rx_pid_rd_val), .stat(pc_stat), .new_full(pc_new), .upd(pc_upd));

  rx_hdr_dec u_dec (
    .clk, .rst_n, .node_id, .is_root, .sec_enabled,
    .cont_avail, .cont_len, .cont_err, .cont_hdr, .rd_addr, .rd_data, .cont_release,
    .sec_req, .sec_rsp_valid, .sec_rsp_ok,
    .dm_sender, .dm_stream, .dm_q, .dm_t1, .dm_t2, .dm_t3,
    .dm_d1_match, .dm_d2_hit, .dm_d2_id, .dm_nd_any, .dm_pick_v, .dm_pick_id, .rx_is_fwd,
    .pc_pid, .rx_pid_rd_id, .pc_stat, .pc_new, .pc_upd, .rx_pid_wr, .rx_pid_wr_id, .rx_pid_wr_val,
    .dlp_rx_start, .dlp_rx_id, .dlp_rx_kind, .dlp_rx_hdr, .dlp_rx_hlen, .dlp_rx_len,
    .dlp_rx_dstat, .dlp_rx_pstat, .dlp_rx_valid, .dlp_rx_data, .dlp_rx_last,
    .ev_undec, .ev_dup, .ev_miss, .ev_d1miss, .ev_d2miss);
endmodule
