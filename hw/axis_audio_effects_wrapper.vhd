library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
library xpm;
use xpm.vcomponents.all;

entity axis_audio_effects_wrapper is
    generic (
        C_AXI_STREAM_DATA_WIDTH : integer := 32;
        AUDIO_DATA_WIDTH        : integer := 24;
        DELAY_ADDR_WIDTH        : integer := 14
    );
    port (
        effect_select_i         : in std_logic_vector(2 downto 0);
        global_effect_enable_i  : in std_logic;
        gain_q2_14_i            : in std_logic_vector(31 downto 0);
        clip_threshold_i        : in std_logic_vector(23 downto 0);
        delay_samples_i         : in std_logic_vector(15 downto 0);
        wet_mix_q1_15_i         : in std_logic_vector(15 downto 0);
        feedback_q1_15_i        : in std_logic_vector(15 downto 0);

        s00_axis_aclk    : in  std_logic;
        s00_axis_aresetn : in  std_logic;
        s00_axis_tready  : out std_logic;
        s00_axis_tdata   : in  std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
        s00_axis_tstrb   : in  std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0);
        s00_axis_tlast   : in  std_logic;
        s00_axis_tvalid  : in  std_logic;

        m00_axis_aclk    : in  std_logic;
        m00_axis_aresetn : in  std_logic;
        m00_axis_tvalid  : out std_logic;
        m00_axis_tdata   : out std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
        m00_axis_tstrb   : out std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0);
        m00_axis_tlast   : out std_logic;
        m00_axis_tready  : in  std_logic
    );
end axis_audio_effects_wrapper;

architecture Behavioral of axis_audio_effects_wrapper is
    constant DELAY_DEPTH : integer := 2 ** DELAY_ADDR_WIDTH;
    constant SAMPLE_MAX  : signed(AUDIO_DATA_WIDTH-1 downto 0) := to_signed(2**(AUDIO_DATA_WIDTH-1)-1, AUDIO_DATA_WIDTH);
    constant SAMPLE_MIN  : signed(AUDIO_DATA_WIDTH-1 downto 0) := to_signed(-2**(AUDIO_DATA_WIDTH-1), AUDIO_DATA_WIDTH);
    constant MIN_CLIP    : signed(AUDIO_DATA_WIDTH-1 downto 0) := to_signed(256, AUDIO_DATA_WIDTH);

    signal valid_s : std_logic := '0';
    signal data_s  : std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0) := (others => '0');
    signal strb_s  : std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0) := (others => '1');
    signal last_s  : std_logic := '0';

    signal pending_s : std_logic := '0';
    signal input_data_s : std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0) := (others => '0');
    signal input_strb_s : std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0) := (others => '1');
    signal input_last_s : std_logic := '0';
    type state_t is (ST_IDLE, ST_PROCESS, ST_ECHO_WAIT, ST_ECHO_CAPTURE, ST_ECHO_MULT, ST_ECHO_OUTPUT);
    signal state_s : state_t := ST_IDLE;

    signal effect_select_r        : std_logic_vector(2 downto 0) := (others => '0');
    signal global_effect_enable_r : std_logic := '0';
    signal gain_r                 : std_logic_vector(31 downto 0) := x"00004000";
    signal clip_threshold_r       : std_logic_vector(23 downto 0) := x"7FFFFF";
    signal delay_len_r            : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := to_unsigned(1024, DELAY_ADDR_WIDTH);
    signal wet_mix_r              : std_logic_vector(15 downto 0) := (others => '0');
    signal feedback_r             : std_logic_vector(15 downto 0) := (others => '0');
    signal tremolo_phase          : unsigned(15 downto 0) := (others => '0');

    signal right_wr_ptr : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal left_wr_ptr  : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal fill_count   : unsigned(DELAY_ADDR_WIDTH downto 0) := (others => '0');
    signal echo_delayed_s : signed(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
    signal echo_dry_s     : signed(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
    signal echo_wet_product_s : signed(39 downto 0) := (others => '0');
    signal echo_fb_product_s  : signed(39 downto 0) := (others => '0');
    signal echo_channel_is_left_s : std_logic := '0';
    signal left_rd_addr  : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal right_rd_addr : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal left_wr_addr  : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal right_wr_addr : unsigned(DELAY_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal left_din      : signed(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
    signal right_din     : signed(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
    signal left_dout     : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
    signal right_dout    : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
    signal left_we       : std_logic := '0';
    signal right_we      : std_logic := '0';

    function sat24(value : signed) return signed is
        variable result : signed(AUDIO_DATA_WIDTH-1 downto 0);
    begin
        if value > resize(SAMPLE_MAX, value'length) then
            result := SAMPLE_MAX;
        elsif value < resize(SAMPLE_MIN, value'length) then
            result := SAMPLE_MIN;
        else
            result := resize(value, AUDIO_DATA_WIDTH);
        end if;
        return result;
    end function;

    function abs_clip_threshold(raw : std_logic_vector(23 downto 0)) return signed is
        variable raw_s : signed(23 downto 0);
        variable pos_s : signed(23 downto 0);
    begin
        raw_s := signed(raw);
        if raw_s < 0 then
            pos_s := -raw_s;
        else
            pos_s := raw_s;
        end if;

        if pos_s < MIN_CLIP then
            return MIN_CLIP;
        elsif pos_s > SAMPLE_MAX then
            return SAMPLE_MAX;
        else
            return pos_s;
        end if;
    end function;

    function apply_gain_clip(
        sample : signed(23 downto 0);
        gain   : std_logic_vector(31 downto 0);
        clip   : std_logic_vector(23 downto 0)) return signed is
        variable gain_s : signed(31 downto 0);
        variable product : signed(55 downto 0);
        variable scaled  : signed(31 downto 0);
        variable clip_s  : signed(23 downto 0);
    begin
        gain_s := signed(gain);
        product := sample * gain_s;
        scaled := resize(shift_right(product, 14), 32);
        clip_s := abs_clip_threshold(clip);
        if scaled > resize(clip_s, scaled'length) then
            return clip_s;
        elsif scaled < -resize(clip_s, scaled'length) then
            return -clip_s;
        else
            return sat24(scaled);
        end if;
    end function;

    function mix_delay(
        dry     : signed(23 downto 0);
        delayed : signed(23 downto 0);
        wet_mix : std_logic_vector(15 downto 0)) return signed is
        variable dry_ext : signed(39 downto 0);
        variable wet_product : signed(39 downto 0);
        variable mixed : signed(39 downto 0);
    begin
        dry_ext := resize(dry, 40);
        wet_product := delayed * signed(wet_mix);
        mixed := dry_ext + shift_right(wet_product, 15);
        return sat24(mixed);
    end function;

    function feedback_sample(
        dry      : signed(23 downto 0);
        delayed  : signed(23 downto 0);
        feedback : std_logic_vector(15 downto 0)) return signed is
        variable fb_product : signed(39 downto 0);
        variable mixed : signed(39 downto 0);
    begin
        fb_product := delayed * signed(feedback);
        mixed := resize(dry, 40) + shift_right(fb_product, 15);
        return sat24(mixed);
    end function;

    function clamp_delay(raw : std_logic_vector(15 downto 0)) return unsigned is
        variable requested : unsigned(15 downto 0);
        variable clamped   : unsigned(DELAY_ADDR_WIDTH-1 downto 0);
    begin
        requested := unsigned(raw);
        if requested = 0 then
            clamped := (others => '0');
        elsif requested >= to_unsigned(DELAY_DEPTH, requested'length) then
            clamped := to_unsigned(DELAY_DEPTH-1, DELAY_ADDR_WIDTH);
        else
            clamped := resize(requested, DELAY_ADDR_WIDTH);
        end if;
        return clamped;
    end function;

    function apply_tremolo(
        sample : signed(23 downto 0);
        depth  : std_logic_vector(15 downto 0);
        phase  : unsigned(15 downto 0)) return signed is
        variable tri_level : unsigned(15 downto 0);
        variable depth_u   : unsigned(15 downto 0);
        variable dip       : unsigned(31 downto 0);
        variable gain_u    : unsigned(15 downto 0);
        variable product   : signed(39 downto 0);
    begin
        if phase(15) = '0' then
            tri_level := resize(phase(14 downto 0), 16);
        else
            tri_level := to_unsigned(32767, 16) - resize(phase(14 downto 0), 16);
        end if;

        depth_u := unsigned(depth);
        if depth_u > to_unsigned(32767, 16) then
            depth_u := to_unsigned(32767, 16);
        end if;

        dip := tri_level * depth_u;
        gain_u := to_unsigned(32767, 16) - resize(shift_right(dip, 15), 16);
        product := sample * signed('0' & gain_u(14 downto 0));
        return sat24(shift_right(product, 15));
    end function;
begin
    s00_axis_tready <= '1' when state_s = ST_IDLE and valid_s = '0' else '0';
    m00_axis_tvalid <= valid_s;
    m00_axis_tdata  <= data_s;
    m00_axis_tstrb  <= strb_s;
    m00_axis_tlast  <= last_s;

    left_delay_ram : xpm_memory_sdpram
        generic map (
            MEMORY_SIZE => DELAY_DEPTH * AUDIO_DATA_WIDTH,
            MEMORY_PRIMITIVE => "block",
            CLOCKING_MODE => "common_clock",
            ECC_MODE => "no_ecc",
            MEMORY_INIT_FILE => "none",
            MEMORY_INIT_PARAM => "0",
            USE_MEM_INIT => 1,
            USE_MEM_INIT_MMI => 0,
            WAKEUP_TIME => "disable_sleep",
            AUTO_SLEEP_TIME => 0,
            MESSAGE_CONTROL => 0,
            USE_EMBEDDED_CONSTRAINT => 0,
            MEMORY_OPTIMIZATION => "true",
            CASCADE_HEIGHT => 0,
            SIM_ASSERT_CHK => 0,
            WRITE_PROTECT => 1,
            WRITE_DATA_WIDTH_A => AUDIO_DATA_WIDTH,
            BYTE_WRITE_WIDTH_A => AUDIO_DATA_WIDTH,
            ADDR_WIDTH_A => DELAY_ADDR_WIDTH,
            RST_MODE_A => "SYNC",
            READ_DATA_WIDTH_B => AUDIO_DATA_WIDTH,
            ADDR_WIDTH_B => DELAY_ADDR_WIDTH,
            READ_RESET_VALUE_B => "0",
            READ_LATENCY_B => 1,
            WRITE_MODE_B => "read_first",
            RST_MODE_B => "SYNC"
        )
        port map (
            sleep => '0',
            clka => s00_axis_aclk,
            ena => '1',
            wea => (0 => left_we),
            addra => std_logic_vector(left_wr_addr),
            dina => std_logic_vector(left_din),
            injectsbiterra => '0',
            injectdbiterra => '0',
            clkb => s00_axis_aclk,
            rstb => not s00_axis_aresetn,
            enb => '1',
            regceb => '1',
            addrb => std_logic_vector(left_rd_addr),
            doutb => left_dout,
            sbiterrb => open,
            dbiterrb => open
        );

    right_delay_ram : xpm_memory_sdpram
        generic map (
            MEMORY_SIZE => DELAY_DEPTH * AUDIO_DATA_WIDTH,
            MEMORY_PRIMITIVE => "block",
            CLOCKING_MODE => "common_clock",
            ECC_MODE => "no_ecc",
            MEMORY_INIT_FILE => "none",
            MEMORY_INIT_PARAM => "0",
            USE_MEM_INIT => 1,
            USE_MEM_INIT_MMI => 0,
            WAKEUP_TIME => "disable_sleep",
            AUTO_SLEEP_TIME => 0,
            MESSAGE_CONTROL => 0,
            USE_EMBEDDED_CONSTRAINT => 0,
            MEMORY_OPTIMIZATION => "true",
            CASCADE_HEIGHT => 0,
            SIM_ASSERT_CHK => 0,
            WRITE_PROTECT => 1,
            WRITE_DATA_WIDTH_A => AUDIO_DATA_WIDTH,
            BYTE_WRITE_WIDTH_A => AUDIO_DATA_WIDTH,
            ADDR_WIDTH_A => DELAY_ADDR_WIDTH,
            RST_MODE_A => "SYNC",
            READ_DATA_WIDTH_B => AUDIO_DATA_WIDTH,
            ADDR_WIDTH_B => DELAY_ADDR_WIDTH,
            READ_RESET_VALUE_B => "0",
            READ_LATENCY_B => 1,
            WRITE_MODE_B => "read_first",
            RST_MODE_B => "SYNC"
        )
        port map (
            sleep => '0',
            clka => s00_axis_aclk,
            ena => '1',
            wea => (0 => right_we),
            addra => std_logic_vector(right_wr_addr),
            dina => std_logic_vector(right_din),
            injectsbiterra => '0',
            injectdbiterra => '0',
            clkb => s00_axis_aclk,
            rstb => not s00_axis_aresetn,
            enb => '1',
            regceb => '1',
            addrb => std_logic_vector(right_rd_addr),
            doutb => right_dout,
            sbiterrb => open,
            dbiterrb => open
        );

    process(s00_axis_aclk)
        variable sample_in  : signed(23 downto 0);
        variable sample_out : signed(23 downto 0);
        variable delayed    : signed(23 downto 0);
        variable write_back : signed(23 downto 0);
        variable delay_len  : unsigned(DELAY_ADDR_WIDTH-1 downto 0);
        variable read_ptr   : unsigned(DELAY_ADDR_WIDTH-1 downto 0);
        variable channel_is_left : boolean;
    begin
        if rising_edge(s00_axis_aclk) then
            if s00_axis_aresetn = '0' then
                valid_s <= '0';
                pending_s <= '0';
                state_s <= ST_IDLE;
                data_s <= (others => '0');
                strb_s <= (others => '1');
                last_s <= '0';
                input_data_s <= (others => '0');
                input_strb_s <= (others => '1');
                input_last_s <= '0';
                right_wr_ptr <= (others => '0');
                left_wr_ptr <= (others => '0');
                fill_count <= (others => '0');
                echo_delayed_s <= (others => '0');
                echo_dry_s <= (others => '0');
                echo_wet_product_s <= (others => '0');
                echo_fb_product_s <= (others => '0');
                echo_channel_is_left_s <= '0';
                left_rd_addr <= (others => '0');
                right_rd_addr <= (others => '0');
                left_wr_addr <= (others => '0');
                right_wr_addr <= (others => '0');
                left_din <= (others => '0');
                right_din <= (others => '0');
                left_we <= '0';
                right_we <= '0';
                effect_select_r <= (others => '0');
                global_effect_enable_r <= '0';
                gain_r <= x"00004000";
                clip_threshold_r <= x"7FFFFF";
                delay_len_r <= to_unsigned(1024, DELAY_ADDR_WIDTH);
                wet_mix_r <= (others => '0');
                feedback_r <= (others => '0');
                tremolo_phase <= (others => '0');
            else
                if valid_s = '1' and m00_axis_tready = '1' then
                    valid_s <= '0';
                end if;
                left_we <= '0';
                right_we <= '0';

                case state_s is
                    when ST_IDLE =>
                        if valid_s = '0' and s00_axis_tvalid = '1' then
                            input_data_s <= s00_axis_tdata;
                            input_strb_s <= s00_axis_tstrb;
                            input_last_s <= s00_axis_tlast;
                            state_s <= ST_PROCESS;
                        end if;

                    when ST_PROCESS =>
                            sample_in := signed(input_data_s(23 downto 0));
                            sample_out := sample_in;
                            delay_len := delay_len_r;
                            channel_is_left := (input_last_s = '1');

                            if global_effect_enable_r = '1' then
                                case effect_select_r is
                                    when "001" =>
                                        sample_out := apply_gain_clip(sample_in, gain_r, clip_threshold_r);
                                        data_s <= input_data_s;
                                        data_s(23 downto 0) <= std_logic_vector(sample_out);
                                        strb_s <= input_strb_s;
                                        last_s <= input_last_s;
                                        valid_s <= '1';
                                        state_s <= ST_IDLE;
                                    when "010" =>
                                        if delay_len /= 0 then
                                            if channel_is_left then
                                                read_ptr := left_wr_ptr - delay_len;
                                                left_rd_addr <= read_ptr;
                                                echo_channel_is_left_s <= '1';
                                            else
                                                read_ptr := right_wr_ptr - delay_len;
                                                right_rd_addr <= read_ptr;
                                                echo_channel_is_left_s <= '0';
                                            end if;
                                            state_s <= ST_ECHO_WAIT;
                                        else
                                            data_s <= input_data_s;
                                            data_s(23 downto 0) <= std_logic_vector(sample_in);
                                            strb_s <= input_strb_s;
                                            last_s <= input_last_s;
                                            valid_s <= '1';
                                            state_s <= ST_IDLE;
                                        end if;
                                    when "011" =>
                                        sample_out := apply_tremolo(sample_in, wet_mix_r, tremolo_phase);
                                        data_s <= input_data_s;
                                        data_s(23 downto 0) <= std_logic_vector(sample_out);
                                        strb_s <= input_strb_s;
                                        last_s <= input_last_s;
                                        valid_s <= '1';
                                        state_s <= ST_IDLE;
                                    when others =>
                                        data_s <= input_data_s;
                                        data_s(23 downto 0) <= std_logic_vector(sample_in);
                                        strb_s <= input_strb_s;
                                        last_s <= input_last_s;
                                        valid_s <= '1';
                                        state_s <= ST_IDLE;
                                end case;
                            else
                                data_s <= input_data_s;
                                data_s(23 downto 0) <= std_logic_vector(sample_in);
                                strb_s <= input_strb_s;
                                last_s <= input_last_s;
                                valid_s <= '1';
                                state_s <= ST_IDLE;
                            end if;

                            if input_last_s = '1' then
                                effect_select_r <= effect_select_i;
                                global_effect_enable_r <= global_effect_enable_i;
                                gain_r <= gain_q2_14_i;
                                clip_threshold_r <= clip_threshold_i;
                                delay_len_r <= clamp_delay(delay_samples_i);
                                wet_mix_r <= wet_mix_q1_15_i;
                                feedback_r <= feedback_q1_15_i;
                                tremolo_phase <= tremolo_phase + unsigned(feedback_r);
                                if fill_count < to_unsigned(DELAY_DEPTH, fill_count'length) then
                                    fill_count <= fill_count + 1;
                                end if;
                            end if;

                    when ST_ECHO_WAIT =>
                        state_s <= ST_ECHO_CAPTURE;

                    when ST_ECHO_CAPTURE =>
                        sample_in := signed(input_data_s(23 downto 0));
                        if echo_channel_is_left_s = '1' then
                            delayed := signed(left_dout);
                        else
                            delayed := signed(right_dout);
                        end if;
                        delay_len := delay_len_r;

                        if fill_count < ('0' & delay_len) then
                            delayed := (others => '0');
                        end if;

                        echo_dry_s <= sample_in;
                        echo_delayed_s <= delayed;
                        state_s <= ST_ECHO_MULT;

                    when ST_ECHO_MULT =>
                        echo_wet_product_s <= echo_delayed_s * signed(wet_mix_r);
                        echo_fb_product_s <= echo_delayed_s * signed(feedback_r);
                        state_s <= ST_ECHO_OUTPUT;

                    when ST_ECHO_OUTPUT =>
                        sample_out := sat24(resize(echo_dry_s, 40) + shift_right(echo_wet_product_s, 15));
                        write_back := sat24(resize(echo_dry_s, 40) + shift_right(echo_fb_product_s, 15));

                        if echo_channel_is_left_s = '1' then
                            left_wr_addr <= left_wr_ptr;
                            left_din <= write_back;
                            left_we <= '1';
                            left_wr_ptr <= left_wr_ptr + 1;
                        else
                            right_wr_addr <= right_wr_ptr;
                            right_din <= write_back;
                            right_we <= '1';
                            right_wr_ptr <= right_wr_ptr + 1;
                        end if;

                        data_s <= input_data_s;
                        data_s(23 downto 0) <= std_logic_vector(sample_out);
                        strb_s <= input_strb_s;
                        last_s <= input_last_s;
                        valid_s <= '1';
                        state_s <= ST_IDLE;
                end case;
            end if;
        end if;
    end process;
end Behavioral;
