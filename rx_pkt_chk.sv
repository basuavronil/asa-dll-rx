// Packet ID checker (5.3.2.1). Compares the received 5-bit packetID with fullPacketID[4:0]+1.
// The spec does not say how "too low" / "too high" is decided across the 5-bit wrap, nor whether the
// stored counter resynchronises after a miss. Assumption: modulo-32 distance d = rx - (full+1):
//   d == 0 -> good; 1..15 -> missing (stored counter resyncs to rx); 16..31 -> duplicate.
module rx_pkt_chk (
  input  logic [4:0] rx_pid,
  input  logic [7:0] full,
  output logic [1:0] stat,      // dll_pkg::dll_stat_e
  output logic [7:0] new_full,
  output logic       upd        // write new_full back
);
  logic [4:0] exp5, d;
  always_comb begin
    exp5 = full[4:0] + 5'd1;
    d    = rx_pid - exp5;
    stat = 2'd0; new_full = full; upd = 1'b0;
    if (d == 5'd0) begin
      stat = 2'd0; new_full = full + 8'd1; upd = 1'b1;
    end else if (d < 5'd16) begin
      stat = 2'd2; new_full = full + 8'd1 + {3'd0, d}; upd = 1'b1;
    end else begin
      stat = 2'd1;
    end
  end
endmodule
