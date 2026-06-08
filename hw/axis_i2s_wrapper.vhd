----------------------------------------------------------------------------
--  Lab 2: AXI Stream FIFO and DMA
----------------------------------------------------------------------------
--  ENGS 128
--	Author: Kendall Farnham
----------------------------------------------------------------------------
--	Description: AXI stream wrapper for controlling I2S audio data flow
----------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

----------------------------------------------------------------------------
-- Entity definition
entity axis_i2s_wrapper is
	generic (
		-- Parameters of Axi Stream Bus Interface S00_AXIS, M00_AXIS
		C_AXI_STREAM_DATA_WIDTH	: integer	:= 32
	);
    Port (
        ----------------------------------------------------------------------------
        -- Fabric clock from Zynq PS or Clocking Wizard in block design
		clk_i : in  std_logic;

        ----------------------------------------------------------------------------
        -- I2S audio codec ports
		-- User controls
		ac_mute_en_i : in STD_LOGIC;
		audio_source_select_i : in STD_LOGIC; -- 0 = DDS source, 1 = codec ADC source

		-- AXI-controlled DDS audio source
		dds_clk_o : out STD_LOGIC;
		left_dds_data_i  : in std_logic_vector(23 downto 0);
		right_dds_data_i : in std_logic_vector(23 downto 0);

		-- Audio Codec I2S controls
        ac_bclk_o : out STD_LOGIC;
        ac_mclk_o : out STD_LOGIC;
        ac_mute_n_o : out STD_LOGIC;	-- Active Low

        -- Audio Codec DAC (audio out)
        ac_dac_data_o : out STD_LOGIC;
        ac_dac_lrclk_o : out STD_LOGIC;

        -- Audio Codec ADC (audio in)
        ac_adc_data_i : in STD_LOGIC;
        ac_adc_lrclk_o : out STD_LOGIC;

        -- Audio data debug ports for System ILA
        dbg_adc_left_data_o  : out std_logic_vector(23 downto 0);
        dbg_adc_right_data_o : out std_logic_vector(23 downto 0);
        dbg_dac_left_data_o  : out std_logic_vector(23 downto 0);
        dbg_dac_right_data_o : out std_logic_vector(23 downto 0);

        ----------------------------------------------------------------------------
        -- AXI Stream Interface (Receiver/Responder)
    	-- Ports of Axi Responder Bus Interface S00_AXIS
		s00_axis_aclk     : in std_logic;
		s00_axis_aresetn  : in std_logic;
		s00_axis_tready   : out std_logic;
		s00_axis_tdata	  : in std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
		s00_axis_tstrb    : in std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0);
		s00_axis_tlast    : in std_logic;
		s00_axis_tvalid   : in std_logic;

        -- AXI Stream Interface (Tranmitter/Controller)
		-- Ports of Axi Controller Bus Interface M00_AXIS
		m00_axis_aclk     : in std_logic;
		m00_axis_aresetn  : in std_logic;
		m00_axis_tvalid   : out std_logic;
		m00_axis_tdata    : out std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
		m00_axis_tstrb    : out std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0);
		m00_axis_tlast    : out std_logic;
		m00_axis_tready   : in std_logic);
end axis_i2s_wrapper;

----------------------------------------------------------------------------
architecture Behavioral of axis_i2s_wrapper is
----------------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------------
constant AC_DATA_WIDTH : integer := 24;

----------------------------------------------------------------------------
-- I2S clock and data signals
----------------------------------------------------------------------------
signal bclk_s  : std_logic := '0';
signal lrclk_s : std_logic := '0';
signal mclk_s  : std_logic := '0';

signal i2s_rx_left_data  : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal i2s_rx_right_data : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal i2s_tx_left_data  : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal i2s_tx_right_data : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');

----------------------------------------------------------------------------
-- I2S receiver to AXI transmitter CDC
----------------------------------------------------------------------------
signal rx_lrclk_d          : std_logic := '0';
signal i2s_to_axi_toggle   : std_logic := '0';
signal i2s_to_axi_left     : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal i2s_to_axi_right    : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal source_select_meta   : std_logic := '0';
signal source_select_sync   : std_logic := '0';
signal tx_toggle_meta      : std_logic := '0';
signal tx_toggle_sync      : std_logic := '0';
signal tx_toggle_prev      : std_logic := '0';
signal tx_new_frame        : std_logic := '0';

----------------------------------------------------------------------------
-- AXI receiver to I2S transmitter CDC
----------------------------------------------------------------------------
signal axi_to_i2s_toggle      : std_logic := '0';
signal axi_to_i2s_left        : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal axi_to_i2s_right       : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal i2s_toggle_meta        : std_logic := '0';
signal i2s_toggle_sync        : std_logic := '0';
signal i2s_toggle_seen        : std_logic := '0';
signal i2s_commit_toggle      : std_logic := '0';
signal i2s_update_pending     : std_logic := '0';
signal tx_lrclk_d             : std_logic := '0';
signal tx_lrclk_rise          : std_logic := '0';

----------------------------------------------------------------------------
-- AXI Stream transmitter FSM (I2S receiver -> M_AXIS)
----------------------------------------------------------------------------
type axis_tx_state_t is (TX_IDLE, TX_SEND_RIGHT, TX_SEND_LEFT);
signal axis_tx_state      : axis_tx_state_t := TX_IDLE;
signal axis_tx_next_state : axis_tx_state_t := TX_IDLE;

signal tx_right_hold : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal tx_left_hold  : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal m_axis_tvalid_s : std_logic;
signal m_axis_tdata_s  : std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
signal m_axis_tlast_s  : std_logic;
signal tx_axis_handshake : std_logic := '0';

----------------------------------------------------------------------------
-- AXI Stream receiver FSM (S_AXIS -> I2S transmitter)
----------------------------------------------------------------------------
type axis_rx_state_t is (RX_WAIT_RIGHT, RX_WAIT_LEFT, RX_WAIT_COMMIT);
signal axis_rx_state      : axis_rx_state_t := RX_WAIT_RIGHT;
signal axis_rx_next_state : axis_rx_state_t := RX_WAIT_RIGHT;

signal rx_right_hold : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal rx_left_hold  : std_logic_vector(AC_DATA_WIDTH-1 downto 0) := (others => '0');
signal s_axis_tready_s   : std_logic;
signal rx_axis_handshake : std_logic := '0';
signal rx_tlast_right_error : std_logic := '0';
signal rx_commit_meta : std_logic := '0';
signal rx_commit_sync : std_logic := '0';
signal rx_commit_seen : std_logic := '0';
signal rx_i2s_commit_done : std_logic := '0';

----------------------------------------------------------------------------
begin
----------------------------------------------------------------------------
-- Component instantiations
----------------------------------------------------------------------------
clock_gen_inst : entity work.i2s_clock_gen
    port map (
        mclk_i          => clk_i,
        mclk_fwd_o      => ac_mclk_o,
        bclk_fwd_o      => ac_bclk_o,
        adc_lrclk_fwd_o => ac_adc_lrclk_o,
        dac_lrclk_fwd_o => ac_dac_lrclk_o,
        mclk_o          => mclk_s,
        bclk_o          => bclk_s,
        lrclk_o         => lrclk_s);

i2s_receiver_inst : entity work.i2s_receiver
    generic map (
        AC_DATA_WIDTH => AC_DATA_WIDTH)
    port map (
        bclk_i             => bclk_s,
        lrclk_i            => lrclk_s,
        left_audio_data_o  => i2s_rx_left_data,
        right_audio_data_o => i2s_rx_right_data,
        adc_serial_data_i  => ac_adc_data_i);

i2s_transmitter_inst : entity work.i2s_transmitter
    generic map (
        AC_DATA_WIDTH => AC_DATA_WIDTH)
    port map (
        bclk_i             => bclk_s,
        lrclk_i            => lrclk_s,
        left_audio_data_i  => i2s_tx_left_data,
        right_audio_data_i => i2s_tx_right_data,
        dac_serial_data_o  => ac_dac_data_o);

----------------------------------------------------------------------------
-- Status signal logic
----------------------------------------------------------------------------
tx_new_frame          <= tx_toggle_sync xor tx_toggle_prev;
tx_axis_handshake     <= m_axis_tvalid_s and m00_axis_tready;
rx_axis_handshake     <= s00_axis_tvalid and s_axis_tready_s;
rx_i2s_commit_done    <= rx_commit_sync xor rx_commit_seen;
rx_tlast_right_error  <= '1' when axis_rx_state = RX_WAIT_RIGHT and
                                  rx_axis_handshake = '1' and
                                  s00_axis_tlast = '1' else '0';
tx_lrclk_rise         <= '1' when lrclk_s = '1' and tx_lrclk_d = '0' else '0';

----------------------------------------------------------------------------
-- Output assignments
----------------------------------------------------------------------------
ac_mute_n_o       <= '1';
dds_clk_o         <= lrclk_s;
dbg_adc_left_data_o  <= i2s_rx_left_data;
dbg_adc_right_data_o <= i2s_rx_right_data;
dbg_dac_left_data_o  <= i2s_tx_left_data;
dbg_dac_right_data_o <= i2s_tx_right_data;
s00_axis_tready   <= s_axis_tready_s;
m00_axis_tvalid   <= m_axis_tvalid_s;
m00_axis_tdata    <= m_axis_tdata_s;
m00_axis_tstrb    <= (others => '1');
m00_axis_tlast    <= m_axis_tlast_s;

m_axis_tvalid_s <= '1' when axis_tx_state = TX_SEND_RIGHT or
                            axis_tx_state = TX_SEND_LEFT else '0';
m_axis_tlast_s  <= '1' when axis_tx_state = TX_SEND_LEFT else '0';
m_axis_tdata_s  <= std_logic_vector(resize(signed(tx_right_hold), C_AXI_STREAM_DATA_WIDTH))
                   when axis_tx_state = TX_SEND_RIGHT else
                   std_logic_vector(resize(signed(tx_left_hold), C_AXI_STREAM_DATA_WIDTH))
                   when axis_tx_state = TX_SEND_LEFT else
                   (others => '0');

s_axis_tready_s <= '1' when s00_axis_aresetn = '1' and
                            (axis_rx_state = RX_WAIT_RIGHT or
                             axis_rx_state = RX_WAIT_LEFT) else '0';

----------------------------------------------------------------------------
-- I2S receiver -> AXI CDC source. Toggle once per full stereo frame at the
-- next right-channel boundary, when both receiver channel registers are stable.
----------------------------------------------------------------------------
i2s_to_axi_source : process(bclk_s)
begin
    if rising_edge(bclk_s) then
        rx_lrclk_d <= lrclk_s;
        source_select_meta <= audio_source_select_i;
        source_select_sync <= source_select_meta;

        if lrclk_s = '1' and rx_lrclk_d = '0' then
            if source_select_sync = '0' then
                i2s_to_axi_right <= right_dds_data_i;
                i2s_to_axi_left  <= left_dds_data_i;
            else
                i2s_to_axi_right <= i2s_rx_right_data;
                i2s_to_axi_left  <= i2s_rx_left_data;
            end if;
            i2s_to_axi_toggle <= not i2s_to_axi_toggle;
        end if;
    end if;
end process i2s_to_axi_source;

----------------------------------------------------------------------------
-- I2S receiver -> AXI CDC destination.
----------------------------------------------------------------------------
i2s_to_axi_sync : process(m00_axis_aclk)
begin
    if rising_edge(m00_axis_aclk) then
        if m00_axis_aresetn = '0' then
            tx_toggle_meta <= '0';
            tx_toggle_sync <= '0';
            tx_toggle_prev <= '0';
        else
            tx_toggle_meta <= i2s_to_axi_toggle;
            tx_toggle_sync <= tx_toggle_meta;
            tx_toggle_prev <= tx_toggle_sync;
        end if;
    end if;
end process i2s_to_axi_sync;

----------------------------------------------------------------------------
-- AXI receiver -> I2S CDC destination. New stereo samples are committed to the
-- I2S transmitter only at the right-channel boundary.
----------------------------------------------------------------------------
axi_to_i2s_dest : process(bclk_s)
begin
    if rising_edge(bclk_s) then
        tx_lrclk_d <= lrclk_s;
        i2s_toggle_meta <= axi_to_i2s_toggle;
        i2s_toggle_sync <= i2s_toggle_meta;

        if i2s_toggle_sync /= i2s_toggle_seen then
            i2s_update_pending <= '1';
            i2s_toggle_seen    <= i2s_toggle_sync;
        end if;

        if i2s_update_pending = '1' and tx_lrclk_rise = '1' then
            i2s_tx_right_data  <= axi_to_i2s_right;
            i2s_tx_left_data   <= axi_to_i2s_left;
            i2s_commit_toggle  <= not i2s_commit_toggle;
            i2s_update_pending <= '0';
        end if;
    end if;
end process axi_to_i2s_dest;

----------------------------------------------------------------------------
-- I2S transmitter commit acknowledgement -> AXI receiver CDC destination.
----------------------------------------------------------------------------
i2s_commit_sync_proc : process(s00_axis_aclk)
begin
    if rising_edge(s00_axis_aclk) then
        if s00_axis_aresetn = '0' then
            rx_commit_meta <= '0';
            rx_commit_sync <= '0';
            rx_commit_seen <= '0';
        else
            rx_commit_meta <= i2s_commit_toggle;
            rx_commit_sync <= rx_commit_meta;

            if axis_rx_state = RX_WAIT_COMMIT and rx_i2s_commit_done = '1' then
                rx_commit_seen <= rx_commit_sync;
            end if;
        end if;
    end if;
end process i2s_commit_sync_proc;

----------------------------------------------------------------------------
-- AXI transmitter FSM state register
----------------------------------------------------------------------------
axis_tx_state_reg : process(m00_axis_aclk)
begin
    if rising_edge(m00_axis_aclk) then
        if m00_axis_aresetn = '0' then
            axis_tx_state <= TX_IDLE;
        else
            axis_tx_state <= axis_tx_next_state;
        end if;
    end if;
end process axis_tx_state_reg;

----------------------------------------------------------------------------
-- AXI transmitter FSM next-state logic
----------------------------------------------------------------------------
axis_tx_next_state_logic : process(axis_tx_state, tx_new_frame, tx_axis_handshake)
begin
    axis_tx_next_state <= axis_tx_state;

    case axis_tx_state is
        when TX_IDLE =>
            if tx_new_frame = '1' then
                axis_tx_next_state <= TX_SEND_RIGHT;
            end if;

        when TX_SEND_RIGHT =>
            if tx_axis_handshake = '1' then
                axis_tx_next_state <= TX_SEND_LEFT;
            end if;

        when TX_SEND_LEFT =>
            if tx_axis_handshake = '1' then
                axis_tx_next_state <= TX_IDLE;
            end if;
    end case;
end process axis_tx_next_state_logic;

----------------------------------------------------------------------------
-- AXI transmitter FSM output/action logic
----------------------------------------------------------------------------
axis_tx_output_logic : process(m00_axis_aclk)
begin
    if rising_edge(m00_axis_aclk) then
        if m00_axis_aresetn = '0' then
            tx_right_hold   <= (others => '0');
            tx_left_hold    <= (others => '0');
        else
            case axis_tx_state is
                when TX_IDLE =>
                    if tx_new_frame = '1' then
                        tx_right_hold <= i2s_to_axi_right;
                        tx_left_hold  <= i2s_to_axi_left;
                    end if;

                when TX_SEND_RIGHT =>
                    null;

                when TX_SEND_LEFT =>
                    null;
            end case;
        end if;
    end if;
end process axis_tx_output_logic;

----------------------------------------------------------------------------
-- AXI receiver FSM state register
----------------------------------------------------------------------------
axis_rx_state_reg : process(s00_axis_aclk)
begin
    if rising_edge(s00_axis_aclk) then
        if s00_axis_aresetn = '0' then
            axis_rx_state <= RX_WAIT_RIGHT;
        else
            axis_rx_state <= axis_rx_next_state;
        end if;
    end if;
end process axis_rx_state_reg;

----------------------------------------------------------------------------
-- AXI receiver FSM next-state logic
----------------------------------------------------------------------------
axis_rx_next_state_logic : process(axis_rx_state, rx_axis_handshake, rx_i2s_commit_done)
begin
    axis_rx_next_state <= axis_rx_state;

    case axis_rx_state is
        when RX_WAIT_RIGHT =>
            if rx_axis_handshake = '1' then
                axis_rx_next_state <= RX_WAIT_LEFT;
            end if;

        when RX_WAIT_LEFT =>
            if rx_axis_handshake = '1' then
                axis_rx_next_state <= RX_WAIT_COMMIT;
            end if;

        when RX_WAIT_COMMIT =>
            if rx_i2s_commit_done = '1' then
                axis_rx_next_state <= RX_WAIT_RIGHT;
            end if;
    end case;
end process axis_rx_next_state_logic;

----------------------------------------------------------------------------
-- AXI receiver FSM output/action logic
----------------------------------------------------------------------------
axis_rx_output_logic : process(s00_axis_aclk)
begin
    if rising_edge(s00_axis_aclk) then
        if s00_axis_aresetn = '0' then
            rx_right_hold      <= (others => '0');
            rx_left_hold       <= (others => '0');
            axi_to_i2s_right   <= (others => '0');
            axi_to_i2s_left    <= (others => '0');
            axi_to_i2s_toggle  <= '0';
        else
            if rx_tlast_right_error = '1' then
                assert false report "AXI Stream TLAST asserted on right sample" severity warning;
            end if;

            case axis_rx_state is
                when RX_WAIT_RIGHT =>
                    if rx_axis_handshake = '1' then
                        rx_right_hold <= s00_axis_tdata(AC_DATA_WIDTH-1 downto 0);
                    end if;

                when RX_WAIT_LEFT =>
                    if rx_axis_handshake = '1' then
                        rx_left_hold      <= s00_axis_tdata(AC_DATA_WIDTH-1 downto 0);
                        axi_to_i2s_right  <= rx_right_hold;
                        axi_to_i2s_left   <= s00_axis_tdata(AC_DATA_WIDTH-1 downto 0);
                        axi_to_i2s_toggle <= not axi_to_i2s_toggle;
                    end if;

                when RX_WAIT_COMMIT =>
                    null;
            end case;
        end if;
    end if;
end process axis_rx_output_logic;

----------------------------------------------------------------------------
end Behavioral;
