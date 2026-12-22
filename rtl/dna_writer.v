`timescale 1ns/1ps

module dna_writer #(
    parameter MAX_CHUNK_BYTES = 64
)(
    input wire clk, reset, start,
    input wire [31:0] file_id, file_bytes, chunk_bytes, group_size, copies,
    input wire [1:0] mode,  // bit 0 adds parity, bit 1 enables replication
    input wire in_valid,
    input wire [7:0] in_byte,
    output wire in_ready,
    output wire packet_valid,
    input wire packet_ready,
    output wire packet_is_parity,
    output wire [31:0] packet_file_id,
    output wire [31:0] packet_id, packet_group, packet_copy, packet_length,
    output wire [MAX_CHUNK_BYTES*8-1:0] packet_payload,
    output reg [31:0] packet_crc, total_data, total_logical, effective_copies,
    output reg done
);
    localparam IDLE = 0, LOAD = 1, DATA_OUT = 2, PARITY_OUT = 3;
    reg [1:0] state;
    localparam BITS = MAX_CHUNK_BYTES * 8;
    reg [BITS-1:0] chunk, next_chunk, parity;
    reg [31:0] remaining, block_size, group_limit;
    reg [31:0] data_id, group_id, copy_id, size_in_group, offset, data_length;
    reg use_parity;
    wire last_in_group = size_in_group == group_limit || remaining == 0;

    `include "crc32_block.vh"

    assign in_ready = state == LOAD;
    assign packet_valid = state == DATA_OUT || state == PARITY_OUT;
    assign packet_is_parity = state == PARITY_OUT;
    assign packet_id = packet_is_parity ? total_data + group_id : data_id;
    assign packet_group = group_id;
    assign packet_copy = copy_id;
    assign packet_length = packet_is_parity ? block_size : data_length;
    assign packet_payload = packet_is_parity ? parity : chunk;
    reg [31:0] active_file_id;
    assign packet_file_id = active_file_id;

    always @* begin
        next_chunk = chunk;
        next_chunk[offset*8 +: 8] = in_byte;
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            done <= 0;
            offset <= 0;
        end else begin
            done <= 0;
            case (state)
                IDLE: if (start) begin
                    active_file_id <= file_id;
                    remaining <= file_bytes;
                    block_size <= chunk_bytes;
                    group_limit <= group_size;
                    use_parity <= mode[0];
                    effective_copies <= mode[1] ? copies : 1;
                    total_data <= (file_bytes + chunk_bytes - 1) / chunk_bytes;
                    total_logical <= (file_bytes + chunk_bytes - 1) / chunk_bytes +
                        (mode[0] ? ((file_bytes + chunk_bytes - 1) / chunk_bytes +
                        group_size - 1) / group_size : 0);
                    chunk <= 0;
                    parity <= 0;
                    data_id <= 0;
                    group_id <= 0;
                    size_in_group <= 0;
                    offset <= 0;
                    copy_id <= 0;
                    state <= LOAD;
                end
                LOAD: if (in_valid) begin
                    remaining <= remaining - 1;
                    chunk <= next_chunk;
                    if (offset + 1 == block_size || remaining == 1) begin
                        data_length <= offset + 1;
                        packet_crc <= crc32_block(next_chunk, block_size);
                        if (use_parity)
                            parity <= parity ^ next_chunk;
                        size_in_group <= size_in_group + 1;
                        state <= DATA_OUT;
                    end else
                        offset <= offset + 1;
                end
                DATA_OUT: if (packet_ready) begin
                    if (copy_id + 1 < effective_copies)
                        copy_id <= copy_id + 1;
                    else begin
                        copy_id <= 0;
                        if (use_parity && last_in_group) begin
                            packet_crc <= crc32_block(parity, block_size);
                            state <= PARITY_OUT;
                        end else if (remaining == 0) begin
                            state <= IDLE;
                            done <= 1;
                        end else begin
                            data_id <= data_id + 1;
                            chunk <= 0;
                            offset <= 0;
                            if (last_in_group) begin
                                size_in_group <= 0;
                                group_id <= group_id + 1;
                            end
                            state <= LOAD;
                        end
                    end
                end
                PARITY_OUT: if (packet_ready) begin
                    if (copy_id + 1 < effective_copies)
                        copy_id <= copy_id + 1;
                    else if (remaining == 0) begin
                        state <= IDLE;
                        done <= 1;
                    end else begin
                        copy_id <= 0;
                        data_id <= data_id + 1;
                        group_id <= group_id + 1;
                        size_in_group <= 0;
                        offset <= 0;
                        chunk <= 0;
                        parity <= 0;
                        state <= LOAD;
                    end
                end
            endcase
        end
    end
endmodule
