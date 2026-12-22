`timescale 1ns/1ps

// Dropout works on stored copies. Each read of a surviving copy gets an
// independent opportunity for each two-bit symbol to change.
module dna_channel #(parameter MAX_CHUNK_BYTES = 64);
    reg [31:0] random_state;
    reg [31:0] word;
    wire [31:0] prng_state = random_state;

    task reseed;
        input [31:0] seed;
        begin
            random_state = (seed ^ (seed >> 16)) * 32'h7feb352d;
            random_state = (random_state ^ (random_state >> 15)) * 32'h846ca68b;
            random_state = random_state ^ (random_state >> 16);
            if (random_state == 0)
                random_state = 32'h9e3779b9;
        end
    endtask

    task draw;
        output [31:0] value;
        begin
            random_state = random_state ^ (random_state << 13);
            random_state = random_state ^ (random_state >> 17);
            random_state = random_state ^ (random_state << 5);
            // Rejection keeps the 0..999999 buckets equally likely.
            while (random_state > 32'd4294000000) begin
                random_state = random_state ^ (random_state << 13);
                random_state = random_state ^ (random_state >> 17);
                random_state = random_state ^ (random_state << 5);
            end
            value = (random_state - 1) % 32'd1000000;
        end
    endtask

    task draw_drop;
        input integer dropout_ppm;
        output lost;
        begin
            lost = 0;
            if (dropout_ppm != 0) begin
                draw(word);
                lost = word < dropout_ppm;
            end
        end
    endtask

    task make_read;
        input [MAX_CHUNK_BYTES*8-1:0] original;
        input integer chunk_bytes, substitution_ppm, force_symbol;
        output [MAX_CHUNK_BYTES*8-1:0] observed;
        output integer substitutions;
        integer i, offset;
        begin
            observed = original;
            substitutions = 0;
            if (substitution_ppm != 0 || force_symbol >= 0) begin
                for (i = 0; i < chunk_bytes*4; i = i + 1) begin
                    offset = (i / 4) * 8 + (3 - i % 4) * 2;
                    if (i == force_symbol) begin
                        observed[offset +: 2] = original[offset +: 2] ^ 2'b01;
                        substitutions = substitutions + 1;
                    end else if (substitution_ppm != 0) begin
                        draw(word);
                        if (word < substitution_ppm) begin
                            draw(word);
                            // Use three equally likely nonzero XOR masks.
                            while (word == 999999)
                                draw(word);
                            observed[offset +: 2] = original[offset +: 2] ^ (1 + word % 3);
                            substitutions = substitutions + 1;
                        end
                    end
                end
            end
        end
    endtask
endmodule
