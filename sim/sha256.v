`timescale 1ns/1ps

// Streaming SHA-256 for the testbench. The original digest stays outside recovery.
module sha256;
    reg [7:0] block_bytes [0:63];
    reg [31:0] hash [0:7];
    reg [63:0] length;
    integer filled;
    wire [255:0] digest = {hash[0], hash[1], hash[2], hash[3],
                           hash[4], hash[5], hash[6], hash[7]};

    function [31:0] rotate_right;
        input [31:0] word;
        input integer bits;
        begin
            rotate_right = (word >> bits) | (word << (32 - bits));
        end
    endfunction

    function [31:0] round_constant;
        input integer i;
        begin
            case (i)
                0: round_constant = 32'h428a2f98;
                1: round_constant = 32'h71374491;
                2: round_constant = 32'hb5c0fbcf;
                3: round_constant = 32'he9b5dba5;
                4: round_constant = 32'h3956c25b;
                5: round_constant = 32'h59f111f1;
                6: round_constant = 32'h923f82a4;
                7: round_constant = 32'hab1c5ed5;
                8: round_constant = 32'hd807aa98;
                9: round_constant = 32'h12835b01;
                10: round_constant = 32'h243185be;
                11: round_constant = 32'h550c7dc3;
                12: round_constant = 32'h72be5d74;
                13: round_constant = 32'h80deb1fe;
                14: round_constant = 32'h9bdc06a7;
                15: round_constant = 32'hc19bf174;
                16: round_constant = 32'he49b69c1;
                17: round_constant = 32'hefbe4786;
                18: round_constant = 32'h0fc19dc6;
                19: round_constant = 32'h240ca1cc;
                20: round_constant = 32'h2de92c6f;
                21: round_constant = 32'h4a7484aa;
                22: round_constant = 32'h5cb0a9dc;
                23: round_constant = 32'h76f988da;
                24: round_constant = 32'h983e5152;
                25: round_constant = 32'ha831c66d;
                26: round_constant = 32'hb00327c8;
                27: round_constant = 32'hbf597fc7;
                28: round_constant = 32'hc6e00bf3;
                29: round_constant = 32'hd5a79147;
                30: round_constant = 32'h06ca6351;
                31: round_constant = 32'h14292967;
                32: round_constant = 32'h27b70a85;
                33: round_constant = 32'h2e1b2138;
                34: round_constant = 32'h4d2c6dfc;
                35: round_constant = 32'h53380d13;
                36: round_constant = 32'h650a7354;
                37: round_constant = 32'h766a0abb;
                38: round_constant = 32'h81c2c92e;
                39: round_constant = 32'h92722c85;
                40: round_constant = 32'ha2bfe8a1;
                41: round_constant = 32'ha81a664b;
                42: round_constant = 32'hc24b8b70;
                43: round_constant = 32'hc76c51a3;
                44: round_constant = 32'hd192e819;
                45: round_constant = 32'hd6990624;
                46: round_constant = 32'hf40e3585;
                47: round_constant = 32'h106aa070;
                48: round_constant = 32'h19a4c116;
                49: round_constant = 32'h1e376c08;
                50: round_constant = 32'h2748774c;
                51: round_constant = 32'h34b0bcb5;
                52: round_constant = 32'h391c0cb3;
                53: round_constant = 32'h4ed8aa4a;
                54: round_constant = 32'h5b9cca4f;
                55: round_constant = 32'h682e6ff3;
                56: round_constant = 32'h748f82ee;
                57: round_constant = 32'h78a5636f;
                58: round_constant = 32'h84c87814;
                59: round_constant = 32'h8cc70208;
                60: round_constant = 32'h90befffa;
                61: round_constant = 32'ha4506ceb;
                62: round_constant = 32'hbef9a3f7;
                63: round_constant = 32'hc67178f2;
                default: round_constant = 0;
            endcase
        end
    endfunction

    task compress;
        integer i;
        reg [31:0] schedule [0:63];
        reg [31:0] a, b, c, d, e, f, g, h, s0, s1, t1, t2;
        begin
            for (i = 0; i < 16; i = i + 1)
                schedule[i] = {block_bytes[4*i], block_bytes[4*i+1],
                               block_bytes[4*i+2], block_bytes[4*i+3]};
            for (i = 16; i < 64; i = i + 1) begin
                s0 = rotate_right(schedule[i-15], 7) ^
                     rotate_right(schedule[i-15], 18) ^ (schedule[i-15] >> 3);
                s1 = rotate_right(schedule[i-2], 17) ^
                     rotate_right(schedule[i-2], 19) ^ (schedule[i-2] >> 10);
                schedule[i] = schedule[i-16] + s0 + schedule[i-7] + s1;
            end
            a = hash[0]; b = hash[1]; c = hash[2]; d = hash[3];
            e = hash[4]; f = hash[5]; g = hash[6]; h = hash[7];
            for (i = 0; i < 64; i = i + 1) begin
                s0 = rotate_right(a, 2) ^ rotate_right(a, 13) ^ rotate_right(a, 22);
                s1 = rotate_right(e, 6) ^ rotate_right(e, 11) ^ rotate_right(e, 25);
                t1 = h + s1 + ((e & f) ^ (~e & g)) + round_constant(i) + schedule[i];
                t2 = s0 + ((a & b) ^ (a & c) ^ (b & c));
                h = g; g = f; f = e; e = d + t1;
                d = c; c = b; b = a; a = t1 + t2;
            end
            hash[0] = hash[0] + a; hash[1] = hash[1] + b;
            hash[2] = hash[2] + c; hash[3] = hash[3] + d;
            hash[4] = hash[4] + e; hash[5] = hash[5] + f;
            hash[6] = hash[6] + g; hash[7] = hash[7] + h;
        end
    endtask

    task begin_hash;
        begin
            hash[0] = 32'h6a09e667; hash[1] = 32'hbb67ae85;
            hash[2] = 32'h3c6ef372; hash[3] = 32'ha54ff53a;
            hash[4] = 32'h510e527f; hash[5] = 32'h9b05688c;
            hash[6] = 32'h1f83d9ab; hash[7] = 32'h5be0cd19;
            filled = 0;
            length = 0;
        end
    endtask

    task put_byte;
        input [7:0] value;
        begin
            block_bytes[filled] = value;
            filled = filled + 1;
            length = length + 8;
            if (filled == 64) begin
                compress;
                filled = 0;
            end
        end
    endtask

    task end_hash;
        output [255:0] result;
        reg [63:0] original_length;
        integer i;
        begin
            original_length = length;
            put_byte(8'h80);
            while (filled != 56)
                put_byte(0);
            for (i = 7; i >= 0; i = i - 1)
                put_byte(original_length[i*8 +: 8]);
            result = {hash[0], hash[1], hash[2], hash[3],
                      hash[4], hash[5], hash[6], hash[7]};
        end
    endtask
endmodule
