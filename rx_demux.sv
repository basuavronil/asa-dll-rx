// Demultiplexer lookups (5.3.2). Combinational view of DemuxTable1 and DemuxTable2.
module rx_demux
  import dll_pkg::*;
(
  input  logic [4:0]        sender,        // nodeID of the sender (header)
  input  logic [5:0]        stream,        // streamID (header)
  input  logic [4:0]        q_tgt,         // target to look up in DemuxTable2
  input  logic [4:0]        t1,            // other header targets (Node-Discover test)
  input  logic [4:0]        t2,
  input  logic [4:0]        t3,
  input  logic [10:0]       dmx1_key [N_DLP],
  input  logic [N_DLP-1:0]  dmx1_valid,
  input  logic [5:0]        dmx2_id  [32],
  input  logic [31:0]       dmx2_valid,
  input  logic [N_DLP-1:0]  rx_is_fwd,     // DLP_RX stream type "Data Forward"
  output logic [N_DLP-1:0]  d1_match,      // local sink: all matching DLP_RX_IDs
  output logic              d2_hit,
  output logic [5:0]        d2_id,
  output logic              nd_any_listed, // any of t1..t3 set in DemuxTable2
  output logic              nd_pick_v,     // a "Data Forward" DLP_RX not yet listed exists
  output logic [5:0]        nd_pick_id
);
  logic [N_DLP-1:0] listed;
  always_comb begin
    for (int i = 0; i < N_DLP; i++)
      d1_match[i] = dmx1_valid[i] && (dmx1_key[i] == {sender, stream});
    d2_hit = dmx2_valid[q_tgt];
    d2_id  = dmx2_id[q_tgt];
    nd_any_listed = (t1 != 5'd0 && dmx2_valid[t1]) || (t2 != 5'd0 && dmx2_valid[t2]) ||
                    (t3 != 5'd0 && dmx2_valid[t3]);
    listed = '0;
    for (int t = 0; t < 32; t++)
      if (dmx2_valid[t]) listed[dmx2_id[t]] = 1'b1;
    nd_pick_v = 1'b0; nd_pick_id = 6'd0;
    for (int i = N_DLP - 1; i >= 0; i--)
      if (rx_is_fwd[i] && !listed[i]) begin nd_pick_v = 1'b1; nd_pick_id = 6'(i); end
  end
endmodule
