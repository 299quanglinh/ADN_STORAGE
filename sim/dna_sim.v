`timescale 1ns/1ps

module dna_sim #(
    parameter MAX_CHUNK_BYTES = 64,
    parameter MAX_DATA_PACKETS = 4096,
    parameter MAX_FILE_BYTES = 131072,
    parameter MAX_COPIES = 8,
    parameter MAX_READ_COUNT = 16
);
    localparam BITS = MAX_CHUNK_BYTES * 8;
    localparam NONE = 0, XOR_PARITY = 1, REPLICATION = 2, HYBRID = 3;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 1, start_write = 0, start_read = 0;
    reg [31:0] file_id = 1;
    integer file_size, chunk_size, xor_group, copy_count, read_count;
    reg [1:0] mode;
    reg in_valid = 0;
    reg [7:0] in_byte;
    wire in_ready, stored_valid, stored_is_parity, writer_done;
    wire [31:0] stored_file_id, stored_id, stored_group, stored_copy, stored_length, stored_crc;
    wire [31:0] total_data, total_logical, effective_copies;
    wire [BITS-1:0] stored_payload;

    reg [31:0] packet_to_fetch = 0, copy_to_fetch = 0;
    wire [31:0] fetched_file_id, fetched_crc;
    wire [BITS-1:0] fetched_payload;
    reg received_valid = 0, received_packet_end = 0;
    reg [31:0] received_file_id, received_id, received_crc;
    reg [BITS-1:0] received_payload;
    wire read_ready, out_valid, reader_done, failed;
    wire [7:0] out_byte;
    wire [31:0] parity_repairs, crc_fallbacks, consensus_choices, erasures;

    dna_writer #(.MAX_CHUNK_BYTES(MAX_CHUNK_BYTES)) writer (
        .clk(clk), .reset(reset), .start(start_write), .file_id(file_id), .file_bytes(file_size),
        .chunk_bytes(chunk_size), .group_size(xor_group), .copies(copy_count), .mode(mode),
        .in_valid(in_valid), .in_byte(in_byte), .in_ready(in_ready),
        .packet_valid(stored_valid), .packet_ready(1'b1), .packet_is_parity(stored_is_parity),
        .packet_file_id(stored_file_id), .packet_id(stored_id), .packet_group(stored_group),
        .packet_copy(stored_copy), .packet_length(stored_length), .packet_payload(stored_payload),
        .packet_crc(stored_crc), .total_data(total_data), .total_logical(total_logical),
        .effective_copies(effective_copies), .done(writer_done)
    );
    packet_memory #(.MAX_CHUNK_BYTES(MAX_CHUNK_BYTES), .MAX_DATA_PACKETS(MAX_DATA_PACKETS),
                    .MAX_COPIES(MAX_COPIES)) storage (
        .clk(clk), .write_valid(stored_valid), .write_id(stored_id), .write_copy(stored_copy),
        .write_file_id(stored_file_id), .write_crc(stored_crc), .write_payload(stored_payload),
        .fetch_id(packet_to_fetch), .fetch_copy(copy_to_fetch), .fetch_file_id(fetched_file_id),
        .fetch_crc(fetched_crc), .fetch_payload(fetched_payload)
    );
    dna_reader #(.MAX_CHUNK_BYTES(MAX_CHUNK_BYTES), .MAX_DATA_PACKETS(MAX_DATA_PACKETS),
                 .MAX_READS_PER_PACKET(MAX_COPIES*MAX_READ_COUNT)) reader (
        .clk(clk), .reset(reset), .start(start_read), .file_id(file_id), .file_bytes(file_size),
        .chunk_bytes(chunk_size), .group_size(xor_group), .total_data(total_data),
        .total_logical(total_logical), .use_parity(mode[0]), .read_valid(received_valid),
        .packet_end(received_packet_end), .read_file_id(received_file_id), .read_packet_id(received_id),
        .read_crc(received_crc), .read_payload(received_payload), .read_ready(read_ready),
        .out_valid(out_valid), .out_ready(1'b1), .out_byte(out_byte), .done(reader_done), .failed(failed),
        .parity_repairs(parity_repairs), .crc_fallbacks(crc_fallbacks),
        .consensus_choices(consensus_choices), .erasures(erasures)
    );
    dna_channel #(.MAX_CHUNK_BYTES(MAX_CHUNK_BYTES)) channel ();
    sha256 reference_hash ();
    sha256 recovered_hash ();

    reg [7:0] input_data [0:MAX_FILE_BYTES-1];
    reg [7:0] output_data [0:MAX_FILE_BYTES-1];
    reg [8*512-1:0] input_path, output_path, csv_path, summary_path, vcd_path;
    reg [8*20-1:0] suite, selected_mode, scenario;
    reg [8*32-1:0] reason;
    reg [31:0] seed_base, seed_now;
    integer dropout_ppm, substitution_ppm, trials, logical_dropout;
    integer drop_id, drop_copy, drop2_id, drop2_copy;
    integer flip_id, flip_copy, flip_read, flip_symbol;
    integer output_size, stored_count, dropped, logical_lost, reads, tested_symbols, substituted;
    integer stored_symbols;
    integer csv_fd, summary_fd, option_status;
    integer total_trials = 0;
    reg success, bytes_match, sha_match, verbose, check_f01;
    reg [255:0] original_digest, output_digest;
    time begin_time, cycles;

    task abort;
        input [8*160-1:0] message;
        begin
            $display("ERROR: %0s", message);
            $finish_and_return(1);
        end
    endtask

    function [8*16-1:0] mode_name;
        input [1:0] value;
        begin
            case (value)
                NONE: mode_name = "NONE";
                XOR_PARITY: mode_name = "XOR_PARITY";
                REPLICATION: mode_name = "REPLICATION_3X";
                HYBRID: mode_name = "HYBRID";
            endcase
        end
    endfunction

    function [7:0] letter;
        input [1:0] symbol;
        begin
            case (symbol)
                0: letter = "A";
                1: letter = "T";
                2: letter = "G";
                3: letter = "C";
            endcase
        end
    endfunction

    integer j, symbol_offset;
    always @(posedge clk) begin
        if (stored_valid) begin
            stored_count = stored_count + 1;
            if (check_f01 && stored_id == 0 && stored_crc !== 32'h400a507b)
                abort("F01 DATA 0 CRC-32 mismatch");
            if (check_f01 && stored_is_parity && stored_payload[47:0] !== 48'h6e0560636b6f)
                abort("F01 PARITY payload mismatch");
            if (verbose) begin
                $write("STORE id=%0d parity=%0b group=%0d copy=%0d valid_bytes=%0d crc=%08h symbols=",
                       stored_id, stored_is_parity, stored_group, stored_copy, stored_length, stored_crc);
                for (j = 0; j < chunk_size*4; j = j + 1) begin
                    symbol_offset = (j / 4)*8 + (3 - j % 4)*2;
                    $write("%c", letter(stored_payload[symbol_offset +: 2]));
                end
                $write("\n");
            end
        end
        if (out_valid) begin
            if (output_size >= file_size)
                abort("Reader emitted more bytes than the input file");
            output_data[output_size] = out_byte;
            output_size = output_size + 1;
            recovered_hash.put_byte(out_byte);
        end
    end

    task load_file;
        input [8*512-1:0] path;
        integer fd, value;
        begin
            fd = $fopen(path, "rb");
            if (fd == 0) abort("Cannot open input file");
            input_path = path;
            file_size = 0;
            reference_hash.begin_hash;
            value = $fgetc(fd);
            while (value != -1) begin
                if (file_size == MAX_FILE_BYTES) abort("Input exceeds MAX_FILE_BYTES");
                input_data[file_size] = value[7:0];
                reference_hash.put_byte(value[7:0]);
                file_size = file_size + 1;
                value = $fgetc(fd);
            end
            $fclose(fd);
            if (file_size == 0) abort("Input file is empty");
            reference_hash.end_hash(original_digest);
        end
    endtask

    task validate_config;
        begin
            if (chunk_size < 1 || chunk_size > MAX_CHUNK_BYTES)
                abort("chunk exceeds the configured maximum or is below 1");
            if ((file_size + chunk_size - 1) / chunk_size > MAX_DATA_PACKETS)
                abort("Too many DATA packets. Use a larger chunk or rebuild with a higher MAX_DATA_PACKETS");
            if (xor_group < 1 || xor_group > MAX_DATA_PACKETS)
                abort("group out of range");
            if (copy_count < 2 || copy_count > MAX_COPIES || read_count < 1 || read_count > MAX_READ_COUNT)
                abort("copies or reads out of range");
            if (dropout_ppm < 0 || dropout_ppm > 1000000 ||
                substitution_ppm < 0 || substitution_ppm > 1000000)
                abort("Error probabilities must be in 0..1000000 ppm");
            if (logical_dropout != 0 && logical_dropout != 1)
                abort("logical_dropout must be 0 or 1");
            if (trials < 1 || trials > 10000)
                abort("trials must be in 1..10000");
            if (flip_id >= 0 && (flip_symbol < 0 || flip_symbol >= chunk_size*4 ||
                flip_copy < -1 || flip_read < -1))
                abort("Invalid forced substitution target");
        end
    endtask

    task send_reads;
        integer pid, cid, rid, forced_position, changes;
        reg group_drop, drop, any_copy;
        reg [BITS-1:0] observation;
        begin
            for (pid = 0; pid < total_logical; pid = pid + 1) begin
                // The reader deasserts ready while resolving the preceding packet.
                while (!read_ready && !reader_done) @(negedge clk);
                if (!read_ready) abort("Reader stopped before receiving all packets");
                if (logical_dropout)
                    channel.draw_drop(dropout_ppm, group_drop);
                any_copy = 0;
                for (cid = 0; cid < effective_copies; cid = cid + 1) begin
                    // The reader deasserts ready while resolving the preceding packet.
                while (!read_ready && !reader_done) @(negedge clk);
                if (!read_ready) abort("Reader stopped before receiving all packets");
                if (logical_dropout) drop = group_drop;
                    else channel.draw_drop(dropout_ppm, drop);
                    if (drop || (pid == drop_id && (drop_copy == -1 || cid == drop_copy)) ||
                                (pid == drop2_id && (drop2_copy == -1 || cid == drop2_copy))) begin
                        dropped = dropped + 1;
                        if (verbose) $display("DROP id=%0d copy=%0d", pid, cid);
                    end else begin
                        any_copy = 1;
                        packet_to_fetch = pid;
                        copy_to_fetch = cid;
                        @(negedge clk);
                        for (rid = 0; rid < read_count; rid = rid + 1) begin
                            forced_position = -1;
                            if (pid == flip_id && (flip_copy == -1 || cid == flip_copy) &&
                                (flip_read == -1 || rid == flip_read))
                                forced_position = flip_symbol;
                            channel.make_read(fetched_payload, chunk_size, substitution_ppm,
                                              forced_position, observation, changes);
                            received_valid = 1;
                            received_file_id = fetched_file_id;
                            received_id = pid;
                            received_crc = fetched_crc;
                            received_payload = observation;
                            reads = reads + 1;
                            tested_symbols = tested_symbols + chunk_size*4;
                            substituted = substituted + changes;
                            if (verbose) $display("READ id=%0d copy=%0d read=%0d substitutions=%0d",
                                                  pid, cid, rid, changes);
                            @(negedge clk);
                            received_valid = 0;
                            if (!read_ready)
                                abort("Reader left RECEIVE before the last packet delimiter");
                        end
                    end
                end
                if (!any_copy) logical_lost = logical_lost + 1;
                received_packet_end = 1;
                @(negedge clk);
                received_packet_end = 0;
            end
        end
    endtask

    task run_trial;
        integer index, waited;
        begin
            @(negedge clk);
            output_size = 0;
            stored_count = 0;
            dropped = 0;
            logical_lost = 0;
            reads = 0;
            tested_symbols = 0;
            substituted = 0;
            channel.reseed(seed_now);
            recovered_hash.begin_hash;
            begin_time = $time;
            start_write = 1;
            @(negedge clk);
            start_write = 0;
            for (index = 0; index < file_size; index = index + 1) begin
                waited = 0;
                while (!in_ready && waited <= MAX_COPIES*2+3) begin
                    @(negedge clk);
                    waited = waited + 1;
                end
                if (!in_ready) abort("Writer timed out waiting for a byte");
                in_byte = input_data[index];
                in_valid = 1;
                @(negedge clk);
                in_valid = 0;
            end
            waited = 0;
            while (!writer_done && waited <= MAX_COPIES*2+3) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (!writer_done || stored_count != total_logical*effective_copies)
                abort("Writer did not emit the expected number of stored copies");
            stored_symbols = stored_count * chunk_size * 4;
            start_read = 1;
            @(negedge clk);
            start_read = 0;
            if (!read_ready) abort("Reader did not accept start");
            send_reads;
            waited = 0;
            while (!reader_done && waited <= file_size + 2*total_data + 8 + (4*chunk_size+1)*(1+effective_copies*read_count)) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (!reader_done) abort("Reader timed out reconstructing the file");
            cycles = ($time - begin_time) / 10;
            bytes_match = !failed && output_size == file_size;
            for (index = 0; index < output_size; index = index + 1)
                if (output_data[index] !== input_data[index])
                    bytes_match = 0;
            recovered_hash.end_hash(output_digest);
            sha_match = !failed && output_digest === original_digest;
            success = bytes_match && sha_match;
            if (failed) reason = "FAIL_UNRECOVERABLE";
            else if (!success) reason = "FAIL_HASH_MISMATCH";
            else if (dropped != 0 || substituted != 0) reason = "OK_RECOVERED";
            else reason = "OK_CLEAN";
            total_trials = total_trials + 1;
        end
    endtask

    task print_trial;
        begin
            $display("%0s seed=%0d %0s bytes_match=%0b sha256_match=%0b stored=%0d dropped=%0d reads=%0d substitutions=%0d cycles=%0d",
                     mode_name(mode), seed_now, reason, bytes_match, sha_match,
                     stored_count, dropped, reads, substituted, cycles);
            $display("Parity repaired=%0d CRC fallback=%0d consensus=%0d erasures=%0d",
                     parity_repairs, crc_fallbacks, consensus_choices, erasures);
            $display("SHA256 input=%064h", original_digest);
            if (!failed) $display("SHA256 output=%064h", output_digest);
        end
    endtask

    task save_output;
        integer fd, index, status;
        begin
            if (output_path != 0 && success) begin
                if (output_path == input_path) abort("Output file must differ from the input");
                fd = $fopen(output_path, "wb");
                if (fd == 0) abort("Cannot open output file");
                for (index = 0; index < output_size; index = index + 1)
                    status = $fputc(output_data[index], fd);
                $fclose(fd);
                fd = $fopen(output_path, "rb");
                if (fd == 0) abort("Cannot verify the saved output file");
                for (index = 0; index < output_size; index = index + 1) begin
                    status = $fgetc(fd);
                    if (status !== {24'b0, output_data[index]})
                        abort("Saved output differs from recovered bytes");
                end
                if ($fgetc(fd) != -1) abort("Unexpected trailing bytes in output");
                $fclose(fd);
                $display("Verified file: %0s", output_path);
            end
        end
    endtask

    task open_csv;
        begin
            if (suite == "main" && (csv_path == "data/sample_short.txt" ||
                csv_path == "data/sample_long.txt" || summary_path == "data/sample_short.txt" ||
                summary_path == "data/sample_long.txt")) abort("Cannot overwrite a sample file");
            if (csv_path == input_path || summary_path == input_path || csv_path == summary_path)
                abort("Input and CSV paths must differ");
            csv_fd = $fopen(csv_path, "w");
            summary_fd = $fopen(summary_path, "w");
            if (csv_fd == 0 || summary_fd == 0) abort("Cannot open CSV output");
            $fdisplay(csv_fd, "scenario,file_bytes,mode,chunk_bytes,group_size,copies,read_count,dropout_ppm,substitution_ppm,logical_dropout,seed,success,reason,stored_packets,stored_symbols,dropped_copies,lost_logical,reads,tested_symbols,substitutions,cycles,parity_repairs,crc_fallbacks,consensus_choices,sha256_match");
            $fdisplay(summary_fd, "scenario,file_bytes,mode,chunk_bytes,group_size,copies,read_count,dropout_ppm,substitution_ppm,logical_dropout,seed_start,trials,successes,recovery_pct,stored_packets,stored_symbols,overhead_pct,mean_dropped_copies,mean_cycles");
        end
    endtask

    task run_batch;
        input integer first_mode, last_mode;
        integer m, trial, successes;
        reg signed [63:0] sum_cycles, sum_drops;
        real rate, overhead, mean_cycles, mean_drops;
        begin
            validate_config;
            for (m = first_mode; m <= last_mode; m = m + 1) begin
                mode = m;
                successes = 0;
                sum_cycles = 0;
                sum_drops = 0;
                for (trial = 0; trial < trials; trial = trial + 1) begin
                    seed_now = seed_base + trial;
                    run_trial;
                    successes = successes + success;
                    sum_cycles = sum_cycles + cycles;
                    sum_drops = sum_drops + dropped;
                    $fdisplay(csv_fd, "%0s,%0d,%0s,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0s,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                        scenario, file_size, mode_name(mode), chunk_size, xor_group,
                        effective_copies, read_count, dropout_ppm, substitution_ppm, logical_dropout,
                        seed_now, success, reason, stored_count, stored_symbols, dropped, logical_lost,
                        reads, tested_symbols, substituted, cycles, parity_repairs, crc_fallbacks,
                        consensus_choices, sha_match);
                end
                rate = 100.0 * successes / trials;
                overhead = 100.0 * (stored_symbols - 4.0*file_size) / (4.0*file_size);
                mean_cycles = 1.0 * sum_cycles / trials;
                mean_drops = 1.0 * sum_drops / trials;
                $fdisplay(summary_fd, "%0s,%0d,%0s,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0.4f,%0d,%0d,%0.4f,%0.4f,%0.4f",
                    scenario, file_size, mode_name(mode), chunk_size, xor_group, effective_copies,
                    read_count, dropout_ppm, substitution_ppm, logical_dropout, seed_base, trials,
                    successes, rate, stored_count, stored_symbols, overhead, mean_drops, mean_cycles);
                $display("%0s bytes=%0d group=%0d drop=%0d sub=%0d %0s %0d/%0d overhead=%0.2f%% cycles=%0.2f",
                    scenario, file_size, xor_group, dropout_ppm, substitution_ppm,
                    mode_name(mode), successes, trials, overhead, mean_cycles);
            end
        end
    endtask

    task run_suites;
        integer tier;
        begin
            chunk_size = 32;
            xor_group = 4;
            copy_count = 3;
            read_count = 1;
            logical_dropout = 0;
            drop_id = -1;
            drop2_id = -1;
            flip_id = -1;
            load_file("data/sample_medium.txt");
            open_csv;
            if (suite == "groups") begin
                scenario = "xor_group_sizes";
                substitution_ppm = 0;
                for (tier = 0; tier < 5; tier = tier + 1) begin
                    dropout_ppm = tier * 50000;
                    seed_base = 50000 + tier * trials;
                    for (xor_group = 2; xor_group <= 8; xor_group = xor_group * 2)
                        run_batch(XOR_PARITY, XOR_PARITY);
                end
            end else begin
                for (tier = 0; tier < 5; tier = tier + 1) begin
                    scenario = "pure_dropout";
                    dropout_ppm = tier * 50000;
                    substitution_ppm = 0;
                    seed_base = 10000 + tier*100;
                    run_batch(NONE, HYBRID);
                    scenario = "mixed_dropout";
                    substitution_ppm = 1000;
                    seed_base = 20000 + tier*100;
                    run_batch(NONE, HYBRID);
                    scenario = "pure_substitution";
                    dropout_ppm = 0;
                    case (tier)
                        0: substitution_ppm = 0;
                        1: substitution_ppm = 1000;
                        2: substitution_ppm = 5000;
                        3: substitution_ppm = 10000;
                        4: substitution_ppm = 20000;
                    endcase
                    seed_base = 30000 + tier*100;
                    run_batch(NONE, HYBRID);
                end
                scenario = "file_size";
                dropout_ppm = 50000;
                substitution_ppm = 1000;
                seed_base = 40000;
                load_file("data/sample_short.txt");
                run_batch(NONE, HYBRID);
                load_file("data/sample_medium.txt");
                run_batch(NONE, HYBRID);
                load_file("data/sample_long.txt");
                run_batch(NONE, HYBRID);
            end
            $fclose(summary_fd);
            $fclose(csv_fd);
            $display("Completed %0d trials. CSV: %0s / %0s", total_trials, csv_path, summary_path);
        end
    endtask


    task expect_trial;
        input [8*48-1:0] label;
        input expected_success;
        input integer expected_repairs, expected_fallback, expected_votes;
        begin
            run_trial;
            if (success !== expected_success || parity_repairs !== expected_repairs ||
                crc_fallbacks !== expected_fallback || consensus_choices !== expected_votes ||
                (!expected_success && (!failed || output_size != 0))) begin
                print_trial;
                $display("Failed check: %0s", label);
                abort("Self-test assertion failed");
            end
            $display("PASS %0s, %0s, %0d cycles", label, reason, cycles);
        end
    endtask

    task selftest;
        reg [255:0] abc;
        begin
            reference_hash.begin_hash;
            reference_hash.put_byte("a");
            reference_hash.put_byte("b");
            reference_hash.put_byte("c");
            reference_hash.end_hash(abc);
            if (abc !== 256'hba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad)
                abort("SHA-256 known-vector check failed");

            load_file("data/f01.txt");
            chunk_size = 6;
            xor_group = 4;
            copy_count = 3;
            read_count = 1;
            dropout_ppm = 0;
            substitution_ppm = 0;
            logical_dropout = 0;
            seed_now = 42;
            drop_id = -1;
            drop2_id = -1;
            drop_copy = -1;
            drop2_copy = -1;
            flip_id = -1;
            check_f01 = 1;
            mode = NONE;
            expect_trial("Clean NONE", 1, 0, 0, 0);
            if (stored_count != 4) abort("Expected 4 DATA copies");
            mode = XOR_PARITY;
            expect_trial("Clean XOR", 1, 0, 0, 0);
            if (stored_count != 5) abort("Expected 4 DATA and 1 PARITY");
            mode = REPLICATION;
            expect_trial("Clean replication", 1, 0, 0, 0);
            if (stored_count != 12) abort("Expected 12 DATA copies");
            mode = HYBRID;
            expect_trial("Clean hybrid", 1, 0, 0, 0);
            if (stored_count != 15) abort("Expected 15 DATA/PARITY copies");
            drop_id = 1;
            drop_copy = 0;
            expect_trial("One physical copy lost", 1, 0, 0, 0);
            if (reads != 14 || dropped != 1) abort("Unexpected copy/read count");

            drop_copy = -1;
            mode = XOR_PARITY;
            expect_trial("XOR recovery with one DATA missing", 1, 1, 0, 0);
            drop2_id = 2;
            expect_trial("Two DATA missing in the same group", 0, 0, 0, 0);
            drop2_id = 4;
            expect_trial("DATA and PARITY both missing", 0, 0, 0, 0);
            drop_id = 4;
            drop2_id = -1;
            expect_trial("Only PARITY is missing", 1, 0, 0, 0);

            drop_id = -1;
            flip_id = 0;
            flip_copy = 0;
            flip_read = 0;
            flip_symbol = 3;
            mode = NONE;
            expect_trial("CRC rejects a corrupted sole read", 0, 0, 0, 0);
            read_count = 2;
            expect_trial("Two reads disagree and CRC finds a valid read", 1, 0, 1, 0);
            read_count = 3;
            expect_trial("Three reads reconstruct by majority vote", 1, 0, 0, 1);
            read_count = 1;
            mode = XOR_PARITY;
            expect_trial("XOR repairs a CRC erasure", 1, 1, 0, 0);

            flip_id = -1;
            dropout_ppm = 1000000;
            logical_dropout = 1;
            mode = HYBRID;
            expect_trial("All logical packets dropped", 0, 0, 0, 0);
            if (reads != 0 || dropped != 15 || logical_lost != 5)
                abort("Total loss counters do not match");
            dropout_ppm = 0;
            logical_dropout = 0;
            mode = XOR_PARITY;
            check_f01 = 0;
            chunk_size = 7;
            xor_group = 3;
            drop_id = 3;
            expect_trial("Final partial group and padding", 1, 1, 0, 0);
            if (stored_count != 6 || output_size != 24) abort("Tail handling is incorrect");
            xor_group = 2;
            drop_id = 1;
            drop2_id = 3;
            expect_trial("One missing DATA in each of two groups", 1, 2, 0, 0);
            $display("PASS all %0d trials and SHA-256 known vector", total_trials);
        end
    endtask

    initial begin
        input_path = "data/f01.txt";
        output_path = 0;
        vcd_path = 0;
        suite = "single";
        selected_mode = "XOR_PARITY";
        scenario = "custom";
        check_f01 = 0;
        verbose = $test$plusargs("verbose");
        option_status = $value$plusargs("suite=%s", suite);
        option_status = $value$plusargs("input=%s", input_path);
        option_status = $value$plusargs("output=%s", output_path);
        option_status = $value$plusargs("vcd=%s", vcd_path);
        option_status = $value$plusargs("mode=%s", selected_mode);
        if (!$value$plusargs("chunk=%d", chunk_size)) chunk_size = suite == "single" ? 6 : 32;
        if (!$value$plusargs("group=%d", xor_group)) xor_group = 4;
        if (!$value$plusargs("copies=%d", copy_count)) copy_count = 3;
        if (!$value$plusargs("reads=%d", read_count)) read_count = 1;
        if (!$value$plusargs("trials=%d", trials)) trials = 30;
        if (!$value$plusargs("dropout_ppm=%d", dropout_ppm)) dropout_ppm = 0;
        if (!$value$plusargs("substitution_ppm=%d", substitution_ppm)) substitution_ppm = 0;
        if (!$value$plusargs("logical_dropout=%d", logical_dropout)) logical_dropout = 0;
        if (!$value$plusargs("seed=%d", seed_base)) seed_base = 42;
        if (!$value$plusargs("drop_id=%d", drop_id)) drop_id = -1;
        if (!$value$plusargs("drop_copy=%d", drop_copy)) drop_copy = -1;
        if (!$value$plusargs("drop2_id=%d", drop2_id)) drop2_id = -1;
        if (!$value$plusargs("drop2_copy=%d", drop2_copy)) drop2_copy = -1;
        if (!$value$plusargs("flip_id=%d", flip_id)) flip_id = -1;
        if (!$value$plusargs("flip_copy=%d", flip_copy)) flip_copy = 0;
        if (!$value$plusargs("flip_read=%d", flip_read)) flip_read = 0;
        if (!$value$plusargs("flip_symbol=%d", flip_symbol)) flip_symbol = 0;
        if (!$value$plusargs("csv=%s", csv_path)) csv_path = "out/trials.csv";
        if (!$value$plusargs("summary=%s", summary_path)) summary_path = "out/summary.csv";
        if (vcd_path != 0) begin
            if (suite != "single" && suite != "selftest")
                abort("VCD is available for single and selftest");
            if (vcd_path == input_path || vcd_path == output_path)
                abort("VCD path must differ from the input and output");
            $dumpfile(vcd_path);
            $dumpvars(1, dna_sim);
            $dumpvars(1, writer);
            $dumpvars(1, reader);
        end
        repeat (2) @(negedge clk);
        reset = 0;
        if (suite == "selftest")
            selftest;
        else if (suite == "main" || suite == "groups") begin
            if (suite == "main" && trials > 100) abort("main has at most 100 seeds per level");
            run_suites;
        end else if (suite == "single" || suite == "custom") begin
            load_file(input_path);
            validate_config;
            if (suite == "custom" && selected_mode == "ALL") begin
                open_csv;
                run_batch(NONE, HYBRID);
                $fclose(summary_fd);
                $fclose(csv_fd);
            end else begin
                case (selected_mode)
                    "NONE": mode = NONE;
                    "XOR_PARITY": mode = XOR_PARITY;
                    "REPLICATION_3X": mode = REPLICATION;
                    "HYBRID": mode = HYBRID;
                    default: abort("Invalid mode (custom accepts ALL)");
                endcase
                if (suite == "custom") begin
                    open_csv;
                    run_batch(mode, mode);
                    $fclose(summary_fd);
                    $fclose(csv_fd);
                end else begin
                    seed_now = seed_base;
                    run_trial;
                    print_trial;
                    save_output;
                end
            end
        end else
            abort("Invalid suite. Use single, custom, main, groups or selftest");
        $finish;
    end
endmodule
