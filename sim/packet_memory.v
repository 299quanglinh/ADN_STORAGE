`timescale 1ns/1ps

module packet_memory #(
    parameter MAX_CHUNK_BYTES = 64,
    parameter MAX_DATA_PACKETS = 4096,
    parameter MAX_COPIES = 8
)(
    input wire clk, write_valid,
    input wire [31:0] write_id, write_copy, write_file_id, write_crc,
    input wire [MAX_CHUNK_BYTES*8-1:0] write_payload,
    input wire [31:0] fetch_id, fetch_copy,
    output wire [31:0] fetch_file_id, fetch_crc,
    output wire [MAX_CHUNK_BYTES*8-1:0] fetch_payload
);
    localparam DEPTH = MAX_DATA_PACKETS * 2 * MAX_COPIES;
    wire [31:0] write_addr = write_id * MAX_COPIES + write_copy;
    wire [31:0] fetch_addr = fetch_id * MAX_COPIES + fetch_copy;
    reg [MAX_CHUNK_BYTES*8+63:0] memory [0:DEPTH-1];

    always @(posedge clk)
        if (write_valid)
            memory[write_addr] <= {write_file_id, write_crc, write_payload};

    assign {fetch_file_id, fetch_crc, fetch_payload} = memory[fetch_addr];
endmodule
