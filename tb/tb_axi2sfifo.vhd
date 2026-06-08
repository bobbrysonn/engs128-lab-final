----------------------------------------------------------------------------
--  Lab 2: AXI Stream FIFO and DMA
----------------------------------------------------------------------------
--  ENGS 128
----------------------------------------------------------------------------
--  Description: I2S -> AXI FIFO -> AXI FIFO -> I2S passthrough testbench
----------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use ieee.math_real.all;

----------------------------------------------------------------------------
entity tb_axi2sfifo is
end tb_axi2sfifo;

----------------------------------------------------------------------------
architecture testbench of tb_axi2sfifo is
----------------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------------
constant AXIS_DATA_WIDTH : integer := 32;
constant AXI_FIFO_DEPTH  : integer := 12;
constant AUDIO_DATA_WIDTH : integer := 24;

constant MCLK_PERIOD : time := 81.38 ns;
constant SAMPLING_FREQ : real := 48000.00;
constant T_SAMPLE : real := 1.0/SAMPLING_FREQ;
constant SINE_FREQ : real := 1000.0;
constant SINE_AMPL : real := real(2**(AUDIO_DATA_WIDTH-1)-1);

----------------------------------------------------------------------------
-- I2S wrapper signals
----------------------------------------------------------------------------
signal clk : std_logic := '0';
signal reset_n : std_logic := '1';
signal mute_en_sw : std_logic := '0';
signal audio_source_select : std_logic := '1';
signal dds_clk : std_logic;
signal left_dds_data  : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
signal right_dds_data : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
signal mute_n, bclk, mclk, data_in, data_out, lrclk : std_logic := '0';

signal bit_count : integer := 0;
signal sine_data, sine_data_tx : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
signal test_num : integer := 0;

----------------------------------------------------------------------------
-- AXI Stream signals
----------------------------------------------------------------------------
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

signal fifo1_m_tdata  : std_logic_vector(AXIS_DATA_WIDTH-1 downto 0);
signal fifo1_m_tstrb  : std_logic_vector((AXIS_DATA_WIDTH/8)-1 downto 0);
signal fifo1_m_tvalid : std_logic;
signal fifo1_m_tready : std_logic;
signal fifo1_m_tlast  : std_logic;

----------------------------------------------------------------------------
begin
----------------------------------------------------------------------------
-- Device under test: AXI Stream I2S wrapper
----------------------------------------------------------------------------
dut : entity work.axis_i2s_wrapper
    generic map (
        C_AXI_STREAM_DATA_WIDTH => AXIS_DATA_WIDTH)
    port map (
        clk_i => clk,
        ac_mute_en_i => mute_en_sw,
        audio_source_select_i => audio_source_select,
        dds_clk_o => dds_clk,
        left_dds_data_i => left_dds_data,
        right_dds_data_i => right_dds_data,
        ac_bclk_o => bclk,
        ac_mclk_o => mclk,
        ac_mute_n_o => mute_n,
        ac_dac_data_o => data_out,
        ac_dac_lrclk_o => open,
        ac_adc_data_i => data_in,
        ac_adc_lrclk_o => lrclk,
        dbg_adc_left_data_o => open,
        dbg_adc_right_data_o => open,
        dbg_dac_left_data_o => open,
        dbg_dac_right_data_o => open,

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

----------------------------------------------------------------------------
-- FIFO 0: I2S AXI transmitter -> FIFO
----------------------------------------------------------------------------
fifo0 : entity work.axis_fifo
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

----------------------------------------------------------------------------
-- FIFO 1: FIFO -> I2S AXI receiver
----------------------------------------------------------------------------
fifo1 : entity work.axis_fifo
    generic map (
        DATA_WIDTH => AXIS_DATA_WIDTH,
        FIFO_DEPTH => AXI_FIFO_DEPTH)
    port map (
        s00_axis_aclk => clk,
        s00_axis_aresetn => reset_n,
        s00_axis_tready => fifo0_m_tready,
        s00_axis_tdata => fifo0_m_tdata,
        s00_axis_tstrb => fifo0_m_tstrb,
        s00_axis_tlast => fifo0_m_tlast,
        s00_axis_tvalid => fifo0_m_tvalid,

        m00_axis_aclk => clk,
        m00_axis_aresetn => reset_n,
        m00_axis_tvalid => fifo1_m_tvalid,
        m00_axis_tdata => fifo1_m_tdata,
        m00_axis_tstrb => fifo1_m_tstrb,
        m00_axis_tlast => fifo1_m_tlast,
        m00_axis_tready => fifo1_m_tready);

----------------------------------------------------------------------------
-- Generate 12.288 MHz MCLK
----------------------------------------------------------------------------
clock_gen_process : process
begin
    clk <= '0';
    wait for MCLK_PERIOD/2;
    loop
        clk <= not clk;
        wait for MCLK_PERIOD/2;
    end loop;
end process clock_gen_process;

----------------------------------------------------------------------------
-- Generate serial ADC audio stimulus
----------------------------------------------------------------------------
generate_audio_data : process
    variable t : real := 0.0;
begin
    loop
        sine_data <= std_logic_vector(to_signed(integer(SINE_AMPL*sin(math_2_pi*SINE_FREQ*t)), AUDIO_DATA_WIDTH));

        wait until lrclk = '1';
        sine_data_tx <= std_logic_vector(unsigned(not(sine_data(AUDIO_DATA_WIDTH-1)) & sine_data(AUDIO_DATA_WIDTH-2 downto 0)));

        bit_count <= AUDIO_DATA_WIDTH-1;
        for i in 0 to AUDIO_DATA_WIDTH-1 loop
            wait until bclk = '0';
            data_in <= sine_data_tx(bit_count-i);
        end loop;

        wait until bclk = '0';
        data_in <= '0';
        bit_count <= AUDIO_DATA_WIDTH-1;

        wait until lrclk = '0';
        for i in 0 to AUDIO_DATA_WIDTH-1 loop
            wait until bclk = '0';
            data_in <= sine_data_tx(bit_count-i);
        end loop;

        wait until bclk = '0';
        data_in <= '0';

        t := t + T_SAMPLE;
    end loop;
end process generate_audio_data;

----------------------------------------------------------------------------
-- Reset and simulation control
----------------------------------------------------------------------------
stim_proc : process
begin
    test_num <= 0;
    reset_n <= '0';
    wait for MCLK_PERIOD*10;
    reset_n <= '1';

    wait for 5 ms;
    test_num <= 1;
    assert false report "PASS: I2S/FIFO/I2S passthrough simulation ran to completion" severity note;
    std.env.stop;
end process stim_proc;

----------------------------------------------------------------------------
end testbench;
