`timescale 1ns/1ps

module dna_reader #(
    parameter MAX_CHUNK_BYTES = 64,
    parameter MAX_DATA_PACKETS = 4096,
    parameter MAX_READS_PER_PACKET = 128
)(
    input wire clk, reset, start,
    input wire [31:0] file_id, file_bytes, chunk_bytes, group_size, total_data, total_logical,
    input wire use_parity,
    input wire read_valid,
    input wire packet_end,   // separate cycle, including packet slots with zero reads
    input wire [31:0] read_file_id, read_packet_id, read_crc,
    input wire [MAX_CHUNK_BYTES*8-1:0] read_payload,
    output wire read_ready,
    output wire out_valid,
    input wire out_ready,
    output wire [7:0] out_byte,
    output reg done, failed,
    output reg [31:0] parity_repairs, crc_fallbacks, consensus_choices, erasures
);
    localparam IDLE = 0, RECEIVE = 1, GROUP_SCAN = 2, GROUP_RESULT = 3, EMIT = 4;
    localparam BITS = MAX_CHUNK_BYTES * 8;
    localparam COUNT_VOTE = 5, PICK_BASE = 6, CHECK_CRC = 7, COMMIT = 8;
    reg [3:0] state;
    reg [31:0] active_file_id, byte_count, block_size, group_limit, data_count, logical_count;
    reg has_parity;
    reg [BITS-1:0] candidates [0:MAX_READS_PER_PACKET-1];
    reg [BITS-1:0] blocks [0:MAX_DATA_PACKETS*2-1];
    reg present [0:MAX_DATA_PACKETS*2-1];
    integer received_count, packet_slot, scan_id, group_id, group_end;
    integer missing_count, missing_id, output_id, output_offset, sent_count;
    reg distinct_reads;
    reg [31:0] target_crc;
    reg [BITS-1:0] group_xor, decoded;
    reg decoded_ok, used_fallback;
    integer sample_index, bit_offset, symbol, winner;
    integer votes [0:3];
    integer first_seen [0:3];
    integer index;
    reg retrying;

    `include "crc32_block.vh"

    assign read_ready = state == RECEIVE;
    assign out_valid = state == EMIT;
    assign out_byte = out_valid ? blocks[output_id][output_offset*8 +: 8] : 8'b0;

    // Each COUNT_VOTE cycle examines one two-bit symbol from one read.
    // PICK_BASE breaks ties by the order in which the symbols appeared.
    // The same CRC circuit checks the consensus and individual retries.
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            done <= 0;
            failed <= 0;
        end else begin
            done <= 0;
            case (state)
                IDLE: if (start) begin
                    active_file_id <= file_id;
                    byte_count <= file_bytes;
                    block_size <= chunk_bytes;
                    group_limit <= group_size;
                    data_count <= total_data;
                    logical_count <= total_logical;
                    has_parity <= use_parity;
                    parity_repairs <= 0;
                    crc_fallbacks <= 0;
                    consensus_choices <= 0;
                    erasures <= 0;
                    failed <= 0;
                    packet_slot <= 0;
                    received_count <= 0;
                    distinct_reads <= 0;
                    state <= RECEIVE;
                end
                RECEIVE: begin
                    if (read_valid && (packet_end || read_file_id != active_file_id ||
                        read_packet_id != packet_slot || received_count >= MAX_READS_PER_PACKET ||
                        (received_count > 0 && target_crc != read_crc))) begin
                        failed <= 1;
                        done <= 1;
                        state <= IDLE;
                    end else if (read_valid) begin
                        candidates[received_count] <= read_payload;
                        received_count <= received_count + 1;
                        if (received_count == 0)
                            target_crc <= read_crc;
                        else if (read_payload != candidates[0])
                            distinct_reads <= 1;
                    end else if (packet_end) begin
                        decoded_ok <= 0;
                        used_fallback <= 0;
                        retrying <= distinct_reads && received_count == 2;
                        sample_index <= 0;
                        bit_offset <= 0;
                        if (received_count == 0) begin
                            decoded <= 0;
                            state <= COMMIT;
                        end else if (distinct_reads && received_count > 2) begin
                            decoded <= 0;
                            for (index = 0; index < 4; index = index + 1) begin
                                votes[index] <= 0;
                                first_seen[index] <= received_count;
                            end
                            state <= COUNT_VOTE;
                        end else begin
                            decoded <= candidates[0];
                            state <= CHECK_CRC;
                        end
                    end
                end
                COUNT_VOTE: begin
                    symbol = {30'b0, candidates[sample_index][bit_offset +: 2]};
                    votes[symbol] <= votes[symbol] + 1;
                    if (votes[symbol] == 0) first_seen[symbol] <= sample_index;
                    if (sample_index + 1 == received_count)
                        state <= PICK_BASE;
                    else
                        sample_index <= sample_index + 1;
                end
                PICK_BASE: begin
                    winner = 0;
                    for (index = 1; index < 4; index = index + 1)
                        if (votes[index] > votes[winner] ||
                            (votes[index] == votes[winner] && first_seen[index] < first_seen[winner]))
                            winner = index;
                    decoded[bit_offset +: 2] <= winner[1:0];
                    sample_index <= 0;
                    if (bit_offset + 2 == block_size*8)
                        state <= CHECK_CRC;
                    else begin
                        bit_offset <= bit_offset + 2;
                        for (index = 0; index < 4; index = index + 1) begin
                            votes[index] <= 0;
                            first_seen[index] <= received_count;
                        end
                        state <= COUNT_VOTE;
                    end
                end
                CHECK_CRC: begin
                    if (crc32_block(decoded, block_size) == target_crc) begin
                        decoded_ok <= 1;
                        used_fallback <= retrying;
                        state <= COMMIT;
                    end else if (distinct_reads && !retrying) begin
                        retrying <= 1;
                        sample_index <= 0;
                        decoded <= candidates[0];
                    end else if (retrying && sample_index + 1 < received_count) begin
                        sample_index <= sample_index + 1;
                        decoded <= candidates[sample_index + 1];
                    end else
                        state <= COMMIT;
                end
                COMMIT: begin
                    present[packet_slot] <= decoded_ok;
                    blocks[packet_slot] <= decoded;
                    if (!decoded_ok)
                        erasures <= erasures + 1;
                    if (used_fallback)
                        crc_fallbacks <= crc_fallbacks + 1;
                    if (decoded_ok && distinct_reads && !used_fallback)
                        consensus_choices <= consensus_choices + 1;
                    received_count <= 0;
                    distinct_reads <= 0;
                    if (packet_slot + 1 == logical_count) begin
                        scan_id <= 0;
                        group_id <= 0;
                        group_end <= (group_limit < data_count) ? group_limit : data_count;
                        group_xor <= 0;
                        missing_count <= 0;
                        state <= GROUP_SCAN;
                    end else begin
                        packet_slot <= packet_slot + 1;
                        state <= RECEIVE;
                    end
                end
                GROUP_SCAN: begin
                    if (present[scan_id])
                        group_xor <= group_xor ^ blocks[scan_id];
                    else begin
                        missing_count <= missing_count + 1;
                        missing_id <= scan_id;
                    end
                    scan_id <= scan_id + 1;
                    if (scan_id + 1 == group_end)
                        state <= GROUP_RESULT;
                end
                GROUP_RESULT: begin
                    if (missing_count > 0 && !(missing_count == 1 && has_parity &&
                        present[data_count + group_id]))
                        failed <= 1;
                    else if (missing_count == 1) begin
                        blocks[missing_id] <= group_xor ^ blocks[data_count + group_id];
                        present[missing_id] <= 1;
                        parity_repairs <= parity_repairs + 1;
                    end
                    if (scan_id == data_count) begin
                        if (failed || (missing_count > 0 && !(missing_count == 1 &&
                            has_parity && present[data_count + group_id]))) begin
                            done <= 1;
                            state <= IDLE;
                        end else begin
                            sent_count <= 0;
                            output_id <= 0;
                            output_offset <= 0;
                            state <= EMIT;
                        end
                    end else begin
                        group_end <= (scan_id + group_limit < data_count) ?
                            scan_id + group_limit : data_count;
                        group_id <= group_id + 1;
                        group_xor <= 0;
                        missing_count <= 0;
                        state <= GROUP_SCAN;
                    end
                end
                EMIT: if (out_ready) begin
                    if (sent_count + 1 == byte_count) begin
                        state <= IDLE;
                        done <= 1;
                    end else begin
                        sent_count <= sent_count + 1;
                        if (output_offset + 1 == block_size) begin
                            output_id <= output_id + 1;
                            output_offset <= 0;
                        end else
                            output_offset <= output_offset + 1;
                    end
                end
            endcase
        end
    end
endmodule
