library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.ENV.ALL;

entity tb_axis_audio_effects_wrapper is
end tb_axis_audio_effects_wrapper;

architecture sim of tb_axis_audio_effects_wrapper is
    constant CLK_PERIOD : time := 8 ns;
    constant DATA_WIDTH : integer := 32;
    constant AUDIO_WIDTH : integer := 24;

    signal clk    : std_logic := '0';
    signal rstn   : std_logic := '0';

    signal effect_select        : std_logic_vector(2 downto 0) := (others => '0');
    signal effect_enable        : std_logic := '0';
    signal gain_q2_14           : std_logic_vector(31 downto 0) := x"00004000";
    signal clip_threshold       : std_logic_vector(23 downto 0) := x"7FFFFF";
    signal delay_samples        : std_logic_vector(15 downto 0) := (others => '0');
    signal wet_mix_q1_15        : std_logic_vector(15 downto 0) := (others => '0');
    signal feedback_q1_15       : std_logic_vector(15 downto 0) := (others => '0');

    signal s_tready : std_logic;
    signal s_tdata  : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
    signal s_tstrb  : std_logic_vector((DATA_WIDTH/8)-1 downto 0) := (others => '1');
    signal s_tlast  : std_logic := '0';
    signal s_tvalid : std_logic := '0';

    signal m_tvalid : std_logic;
    signal m_tdata  : std_logic_vector(DATA_WIDTH-1 downto 0);
    signal m_tstrb  : std_logic_vector((DATA_WIDTH/8)-1 downto 0);
    signal m_tlast  : std_logic;
    signal m_tready : std_logic := '1';

    function pack_sample(sample : integer) return std_logic_vector is
        variable word : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
    begin
        word(AUDIO_WIDTH-1 downto 0) := std_logic_vector(to_signed(sample, AUDIO_WIDTH));
        return word;
    end function;

    function sample_value(word : std_logic_vector) return integer is
    begin
        return to_integer(signed(word(AUDIO_WIDTH-1 downto 0)));
    end function;

    procedure send_sample(
        signal tvalid : out std_logic;
        signal tdata  : out std_logic_vector(DATA_WIDTH-1 downto 0);
        signal tlast  : out std_logic;
        signal tready : in  std_logic;
        constant sample : in integer;
        constant last   : in std_logic) is
    begin
        wait until rising_edge(clk);
        while tready /= '1' loop
            wait until rising_edge(clk);
        end loop;

        tdata  <= pack_sample(sample);
        tlast  <= last;
        tvalid <= '1';
        wait until rising_edge(clk);
        while tready /= '1' loop
            wait until rising_edge(clk);
        end loop;
        tvalid <= '0';
        tlast  <= '0';
    end procedure;

    procedure expect_sample(
        signal tvalid : in std_logic;
        signal tdata  : in std_logic_vector(DATA_WIDTH-1 downto 0);
        signal tlast  : in std_logic;
        constant expected_sample : in integer;
        constant expected_last   : in std_logic;
        constant label_text      : in string;
        constant tolerance       : in integer := 0) is
        variable actual : integer;
        variable diff   : integer;
    begin
        wait until rising_edge(clk);
        while tvalid /= '1' loop
            wait until rising_edge(clk);
        end loop;

        actual := sample_value(tdata);
        if actual > expected_sample then
            diff := actual - expected_sample;
        else
            diff := expected_sample - actual;
        end if;

        assert diff <= tolerance
            report label_text & ": expected sample " & integer'image(expected_sample) &
                   ", got " & integer'image(actual)
            severity failure;

        assert tlast = expected_last
            report label_text & ": expected tlast " & std_logic'image(expected_last) &
                   ", got " & std_logic'image(tlast)
            severity failure;
    end procedure;

    procedure drain_sample(
        signal tvalid : in std_logic;
        constant label_text : in string) is
    begin
        wait until rising_edge(clk);
        while tvalid /= '1' loop
            wait until rising_edge(clk);
        end loop;
        report label_text;
    end procedure;

begin
    clk <= not clk after CLK_PERIOD/2;

    dut : entity work.axis_audio_effects_wrapper
        generic map (
            C_AXI_STREAM_DATA_WIDTH => DATA_WIDTH,
            AUDIO_DATA_WIDTH        => AUDIO_WIDTH,
            DELAY_ADDR_WIDTH        => 4
        )
        port map (
            effect_select_i        => effect_select,
            global_effect_enable_i => effect_enable,
            gain_q2_14_i           => gain_q2_14,
            clip_threshold_i       => clip_threshold,
            delay_samples_i        => delay_samples,
            wet_mix_q1_15_i        => wet_mix_q1_15,
            feedback_q1_15_i       => feedback_q1_15,
            s00_axis_aclk          => clk,
            s00_axis_aresetn       => rstn,
            s00_axis_tready        => s_tready,
            s00_axis_tdata         => s_tdata,
            s00_axis_tstrb         => s_tstrb,
            s00_axis_tlast         => s_tlast,
            s00_axis_tvalid        => s_tvalid,
            m00_axis_aclk          => clk,
            m00_axis_aresetn       => rstn,
            m00_axis_tvalid        => m_tvalid,
            m00_axis_tdata         => m_tdata,
            m00_axis_tstrb         => m_tstrb,
            m00_axis_tlast         => m_tlast,
            m00_axis_tready        => m_tready
        );

    stim : process
    begin
        report "Starting axis_audio_effects_wrapper self-checking simulation";

        rstn <= '0';
        wait for 10 * CLK_PERIOD;
        rstn <= '1';
        wait for 4 * CLK_PERIOD;

        report "TEST 1: passthrough keeps signed sample and tlast unchanged";
        effect_enable <= '0';
        effect_select <= "000";
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 12345, '0');
        expect_sample(m_tvalid, m_tdata, m_tlast, 12345, '0', "passthrough right sample");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, -2345, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, -2345, '1', "passthrough left sample");

        report "TEST 2: distortion clips amplified samples instead of wrapping";
        effect_enable  <= '1';
        effect_select  <= "001";
        gain_q2_14     <= x"00008000";
        clip_threshold <= std_logic_vector(to_signed(1000, AUDIO_WIDTH));
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 0, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 0, '1', "distortion parameter latch sample");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 900, '0');
        expect_sample(m_tvalid, m_tdata, m_tlast, 1000, '0', "positive distortion saturation");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, -900, '0');
        expect_sample(m_tvalid, m_tdata, m_tlast, -1000, '0', "negative distortion saturation");

        report "TEST 3: echo produces a delayed wet impulse";
        effect_select  <= "010";
        gain_q2_14     <= x"00004000";
        clip_threshold <= x"7FFFFF";
        delay_samples  <= std_logic_vector(to_unsigned(2, 16));
        wet_mix_q1_15  <= std_logic_vector(to_unsigned(16384, 16));
        feedback_q1_15 <= (others => '0');
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 0, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 0, '1', "echo parameter latch sample");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 4000, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 4000, '1', "echo dry impulse");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 0, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 0, '1', "echo pre-delay sample");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 0, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 2000, '1', "echo delayed wet impulse", 1);

        report "TEST 4: tremolo modulates the amplitude over successive samples";
        effect_select  <= "011";
        wet_mix_q1_15  <= std_logic_vector(to_unsigned(32767, 16));
        feedback_q1_15 <= std_logic_vector(to_unsigned(16384, 16));
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 0, '1');
        drain_sample(m_tvalid, "tremolo parameter latch sample drained");
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 10000, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 10000, '1', "tremolo first sample near full scale", 2);
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 10000, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 5000, '1', "tremolo second sample near half scale", 10);
        send_sample(s_tvalid, s_tdata, s_tlast, s_tready, 10000, '1');
        expect_sample(m_tvalid, m_tdata, m_tlast, 0, '1', "tremolo third sample near minimum", 10);

        report "All axis_audio_effects_wrapper simulation checks passed";
        wait for 10 * CLK_PERIOD;
        finish;
    end process;

end sim;
