----------------------------------------------------------------------------
--  Lab 3: Streaming Audio DSP
----------------------------------------------------------------------------
--  Description:
--    Full streaming-path testbench for report waveforms:
--      DDS model -> AXIS Tx -> FIFO -> FIR -> FIFO -> AXIS Rx -> I2S Tx
--
--    The DDS is modeled in the testbench by updating left/right sample
--    inputs on the wrapper's dds_clk_o. The AXI-Lite DDS register interface
--    is validated in hardware/software; this simulation focuses on the
--    streaming FIR datapath and AXI Stream handshakes.
----------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use ieee.math_real.all;

entity tb_lab3_dsp_path is
end tb_lab3_dsp_path;

architecture testbench of tb_lab3_dsp_path is

constant AXIS_DATA_WIDTH  : integer := 32;
constant AUDIO_DATA_WIDTH : integer := 24;
constant AXI_FIFO_DEPTH   : integer := 12;

constant MCLK_PERIOD   : time := 81.38 ns; -- 12.288 MHz
constant SAMPLE_RATE   : real := 48000.0;
constant DDS_FREQ      : real := 1000.0;
constant DDS_AMPLITUDE : real := real(2**(AUDIO_DATA_WIDTH-2));

signal clk     : std_logic := '0';
signal reset_n : std_logic := '0';

signal ac_bclk      : std_logic;
signal ac_mclk      : std_logic;
signal ac_mute_n    : std_logic;
signal ac_dac_data  : std_logic;
signal ac_dac_lrclk : std_logic;
signal ac_adc_lrclk : std_logic;
signal ac_adc_data  : std_logic := '0';

signal audio_source_select : std_logic := '0'; -- 0 = DDS
signal dds_clk             : std_logic;
signal left_dds_data       : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
signal right_dds_data      : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');

signal dbg_dac_left_data  : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
signal dbg_dac_right_data : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);

signal filter_select : std_logic_vector(1 downto 0) := "00";
signal filter_enable : std_logic := '1';

signal i2s_m_tdata  : std_logic_vector(AXIS_DATA_WIDTH-1 downto 0);
signal i2s_m_tstrb  : std_logic_vector((AXIS_DATA_WIDTH/8)-1 downto 0);
signal i2s_m_tvalid : std_logic;
signal i2s_m_tready : std_logic;
signal i2s_m_tlast  : std_logic;

signal fifo0_m_tdata  : std_logic_vector(AXIS_DATA_WIDTH-1 downto 0);
signal fifo0_m_tstrb  : std_logic_vector((AXIS_DATA_WIDTH/8)-1 downto 0);
signal fifo0_m_tvalid : std_logic;
signal fifo0_m_tready : std_logic;
signal fifo0_m_tlast  : std_logic;

signal fir_m_tdata  : std_logic_vector(AXIS_DATA_WIDTH-1 downto 0);
signal fir_m_tstrb  : std_logic_vector((AXIS_DATA_WIDTH/8)-1 downto 0);
signal fir_m_tvalid : std_logic;
signal fir_m_tready : std_logic;
signal fir_m_tlast  : std_logic;

signal fifo1_m_tdata  : std_logic_vector(AXIS_DATA_WIDTH-1 downto 0);
signal fifo1_m_tstrb  : std_logic_vector((AXIS_DATA_WIDTH/8)-1 downto 0);
signal fifo1_m_tvalid : std_logic;
signal fifo1_m_tready : std_logic;
signal fifo1_m_tlast  : std_logic;

signal source_handshake : std_logic;
signal fir_in_handshake : std_logic;
signal fir_out_handshake : std_logic;
signal sink_handshake : std_logic;
signal sample_count : integer := 0;
signal source_handshake_count : integer := 0;
signal fir_in_handshake_count : integer := 0;
signal fir_out_handshake_count : integer := 0;
signal sink_handshake_count : integer := 0;

begin

source_handshake  <= i2s_m_tvalid and i2s_m_tready;
fir_in_handshake  <= fifo0_m_tvalid and fifo0_m_tready;
fir_out_handshake <= fir_m_tvalid and fir_m_tready;
sink_handshake    <= fifo1_m_tvalid and fifo1_m_tready;

i2s_wrapper_inst : entity work.axis_i2s_wrapper
    generic map (
        C_AXI_STREAM_DATA_WIDTH => AXIS_DATA_WIDTH)
    port map (
        clk_i => clk,
        ac_mute_en_i => '0',
        audio_source_select_i => audio_source_select,
        dds_clk_o => dds_clk,
        left_dds_data_i => left_dds_data,
        right_dds_data_i => right_dds_data,
        ac_bclk_o => ac_bclk,
        ac_mclk_o => ac_mclk,
        ac_mute_n_o => ac_mute_n,
        ac_dac_data_o => ac_dac_data,
        ac_dac_lrclk_o => ac_dac_lrclk,
        ac_adc_data_i => ac_adc_data,
        ac_adc_lrclk_o => ac_adc_lrclk,
        dbg_adc_left_data_o => open,
        dbg_adc_right_data_o => open,
        dbg_dac_left_data_o => dbg_dac_left_data,
        dbg_dac_right_data_o => dbg_dac_right_data,
        s00_axis_aclk => clk,
        s00_axis_aresetn => reset_n,
        s00_axis_tready => fifo1_m_tready,
        s00_axis_tdata => fifo1_m_tdata,
        s00_axis_tstrb => fifo1_m_tstrb,
        s00_axis_tlast => fifo1_m_tlast,
        s00_axis_tvalid => fifo1_m_tvalid,
        m00_axis_aclk => clk,
        m00_axis_aresetn => reset_n,
        m00_axis_tvalid => i2s_m_tvalid,
        m00_axis_tdata => i2s_m_tdata,
        m00_axis_tstrb => i2s_m_tstrb,
        m00_axis_tlast => i2s_m_tlast,
        m00_axis_tready => i2s_m_tready);

fifo0_inst : entity work.axis_fifo
    generic map (
        DATA_WIDTH => AXIS_DATA_WIDTH,
        FIFO_DEPTH => AXI_FIFO_DEPTH)
    port map (
        s00_axis_aclk => clk,
        s00_axis_aresetn => reset_n,
        s00_axis_tready => i2s_m_tready,
        s00_axis_tdata => i2s_m_tdata,
        s00_axis_tstrb => i2s_m_tstrb,
        s00_axis_tlast => i2s_m_tlast,
        s00_axis_tvalid => i2s_m_tvalid,
        m00_axis_aclk => clk,
        m00_axis_aresetn => reset_n,
        m00_axis_tvalid => fifo0_m_tvalid,
        m00_axis_tdata => fifo0_m_tdata,
        m00_axis_tstrb => fifo0_m_tstrb,
        m00_axis_tlast => fifo0_m_tlast,
        m00_axis_tready => fifo0_m_tready);

fir_inst : entity work.axis_fir_wrapper
    generic map (
        C_AXI_STREAM_DATA_WIDTH => AXIS_DATA_WIDTH,
        AUDIO_DATA_WIDTH => AUDIO_DATA_WIDTH)
    port map (
        filter_select_i => filter_select,
        filter_enable_i => filter_enable,
        s00_axis_aclk => clk,
        s00_axis_aresetn => reset_n,
        s00_axis_tready => fifo0_m_tready,
        s00_axis_tdata => fifo0_m_tdata,
        s00_axis_tstrb => fifo0_m_tstrb,
        s00_axis_tlast => fifo0_m_tlast,
        s00_axis_tvalid => fifo0_m_tvalid,
        m00_axis_aclk => clk,
        m00_axis_aresetn => reset_n,
        m00_axis_tvalid => fir_m_tvalid,
        m00_axis_tdata => fir_m_tdata,
        m00_axis_tstrb => fir_m_tstrb,
        m00_axis_tlast => fir_m_tlast,
        m00_axis_tready => fir_m_tready);

fifo1_inst : entity work.axis_fifo
    generic map (
        DATA_WIDTH => AXIS_DATA_WIDTH,
        FIFO_DEPTH => AXI_FIFO_DEPTH)
    port map (
        s00_axis_aclk => clk,
        s00_axis_aresetn => reset_n,
        s00_axis_tready => fir_m_tready,
        s00_axis_tdata => fir_m_tdata,
        s00_axis_tstrb => fir_m_tstrb,
        s00_axis_tlast => fir_m_tlast,
        s00_axis_tvalid => fir_m_tvalid,
        m00_axis_aclk => clk,
        m00_axis_aresetn => reset_n,
        m00_axis_tvalid => fifo1_m_tvalid,
        m00_axis_tdata => fifo1_m_tdata,
        m00_axis_tstrb => fifo1_m_tstrb,
        m00_axis_tlast => fifo1_m_tlast,
        m00_axis_tready => fifo1_m_tready);

clock_gen_process : process
begin
    clk <= '0';
    wait for MCLK_PERIOD/2;
    loop
        clk <= not clk;
        wait for MCLK_PERIOD/2;
    end loop;
end process clock_gen_process;

dds_model_process : process
    variable n : integer := 0;
    variable sample_real : real;
    variable sample_int : integer;
begin
    wait until reset_n = '1';
    loop
        wait until rising_edge(dds_clk);
        sample_real := DDS_AMPLITUDE * sin(math_2_pi * DDS_FREQ * real(n) / SAMPLE_RATE);
        sample_int := integer(sample_real);
        left_dds_data <= std_logic_vector(to_signed(sample_int, AUDIO_DATA_WIDTH));
        right_dds_data <= std_logic_vector(to_signed(sample_int, AUDIO_DATA_WIDTH));
        n := n + 1;
        sample_count <= n;
    end loop;
end process dds_model_process;

handshake_count_process : process(clk)
begin
    if rising_edge(clk) then
        if reset_n = '0' then
            source_handshake_count <= 0;
            fir_in_handshake_count <= 0;
            fir_out_handshake_count <= 0;
            sink_handshake_count <= 0;
        else
            if source_handshake = '1' then
                source_handshake_count <= source_handshake_count + 1;
            end if;

            if fir_in_handshake = '1' then
                fir_in_handshake_count <= fir_in_handshake_count + 1;
            end if;

            if fir_out_handshake = '1' then
                fir_out_handshake_count <= fir_out_handshake_count + 1;
            end if;

            if sink_handshake = '1' then
                sink_handshake_count <= sink_handshake_count + 1;
            end if;
        end if;
    end if;
end process handshake_count_process;

stim_proc : process
begin
    filter_enable <= '1';
    filter_select <= "00";
    reset_n <= '0';
    wait for 20*MCLK_PERIOD;
    reset_n <= '1';

    -- Stop once enough full-path samples have reached the I2S sink for
    -- waveform evidence. The timeout catches broken ready/valid wiring.
    wait until sink_handshake_count >= 8 for 5 ms;

    assert source_handshake_count > 0 and fir_in_handshake_count > 0 and
           fir_out_handshake_count > 0 and sink_handshake_count >= 8
        report "Expected AXI Stream handshakes were not observed in Lab 3 DSP path"
        severity error;

    assert false report "PASS: Lab 3 DDS/FIFO/FIR/FIFO/I2S streaming path ran to completion" severity note;
    std.env.stop;
end process stim_proc;

end testbench;
