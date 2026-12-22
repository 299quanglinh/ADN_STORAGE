// CRC-32/ISO-HDLC. Byte 0 occupies payload[7:0].
function [31:0] crc32_block;
    input [MAX_CHUNK_BYTES*8-1:0] payload;
    input integer byte_count;
    integer byte_index, bit_index;
    reg [31:0] crc;
    begin
        crc = 32'hffffffff;
        for (byte_index = 0; byte_index < MAX_CHUNK_BYTES; byte_index = byte_index + 1)
        if (byte_index < byte_count) begin
            crc = crc ^ {24'b0, payload[byte_index*8 +: 8]};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                crc = (crc >> 1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
        crc32_block = ~crc;
    end
endfunction
