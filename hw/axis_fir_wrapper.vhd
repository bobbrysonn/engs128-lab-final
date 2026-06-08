----------------------------------------------------------------------------
--  Lab 3: Streaming Audio DSP
----------------------------------------------------------------------------
--  Description:
--    AXI Stream wrapper for four selectable stereo FIR filters.
--
--    Input stream contract, inherited from axis_i2s_wrapper:
--      beat 0: right audio sample, TLAST = 0
--      beat 1: left  audio sample, TLAST = 1
--
--    filter_select_i:
--      00 = fir_compiler_0, low-pass
--      01 = fir_compiler_1, high-pass
--      10 = fir_compiler_2, band-pass
--      11 = fir_compiler_3, band-stop
--
--    filter_enable_i = 0 passes AXI Stream data through unfiltered.
----------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity axis_fir_wrapper is
    generic (
        C_AXI_STREAM_DATA_WIDTH : integer := 32;
        AUDIO_DATA_WIDTH        : integer := 24
    );
    port (
        filter_select_i : in std_logic_vector(1 downto 0);
        filter_enable_i : in std_logic;

        -- AXI Stream responder input
        s00_axis_aclk    : in  std_logic;
        s00_axis_aresetn : in  std_logic;
        s00_axis_tready  : out std_logic;
        s00_axis_tdata   : in  std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
        s00_axis_tstrb   : in  std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0);
        s00_axis_tlast   : in  std_logic;
        s00_axis_tvalid  : in  std_logic;

        -- AXI Stream controller output
        m00_axis_aclk    : in  std_logic;
        m00_axis_aresetn : in  std_logic;
        m00_axis_tvalid  : out std_logic;
        m00_axis_tdata   : out std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);
        m00_axis_tstrb   : out std_logic_vector((C_AXI_STREAM_DATA_WIDTH/8)-1 downto 0);
        m00_axis_tlast   : out std_logic;
        m00_axis_tready  : in  std_logic
    );
end axis_fir_wrapper;

architecture Behavioral of axis_fir_wrapper is

----------------------------------------------------------------------------
-- FIR Compiler IP declarations
----------------------------------------------------------------------------
component fir_compiler_0 is
    port (
        aclk               : in  std_logic;
        s_axis_data_tvalid : in  std_logic;
        s_axis_data_tready : out std_logic;
        s_axis_data_tdata  : in  std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
        m_axis_data_tvalid : out std_logic;
        m_axis_data_tready : in  std_logic;
        m_axis_data_tdata  : out std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0)
    );
end component;

component fir_compiler_1 is
    port (
        aclk               : in  std_logic;
        s_axis_data_tvalid : in  std_logic;
        s_axis_data_tready : out std_logic;
        s_axis_data_tdata  : in  std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
        m_axis_data_tvalid : out std_logic;
        m_axis_data_tready : in  std_logic;
        m_axis_data_tdata  : out std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0)
    );
end component;

component fir_compiler_2 is
    port (
        aclk               : in  std_logic;
        s_axis_data_tvalid : in  std_logic;
        s_axis_data_tready : out std_logic;
        s_axis_data_tdata  : in  std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
        m_axis_data_tvalid : out std_logic;
        m_axis_data_tready : in  std_logic;
        m_axis_data_tdata  : out std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0)
    );
end component;

component fir_compiler_3 is
    port (
        aclk               : in  std_logic;
        s_axis_data_tvalid : in  std_logic;
        s_axis_data_tready : out std_logic;
        s_axis_data_tdata  : in  std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
        m_axis_data_tvalid : out std_logic;
        m_axis_data_tready : in  std_logic;
        m_axis_data_tdata  : out std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0)
    );
end component;

type sample_array_t is array (0 to 3) of std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
type bit_array_t    is array (0 to 3) of std_logic;

type output_state_t is (OUT_IDLE, OUT_SEND_RIGHT, OUT_SEND_LEFT);

signal axis_clk    : std_logic;
signal axis_resetn : std_logic;

signal filter_select_meta : std_logic_vector(1 downto 0) := (others => '0');
signal filter_select_sync : std_logic_vector(1 downto 0) := (others => '0');
signal filter_enable_meta : std_logic := '0';
signal filter_enable_sync : std_logic := '0';

signal expect_left : std_logic := '0';

signal right_s_tvalid : bit_array_t := (others => '0');
signal right_s_tready : bit_array_t := (others => '0');
signal right_s_tdata  : sample_array_t := (others => (others => '0'));
signal right_m_tvalid : bit_array_t := (others => '0');
signal right_m_tready : bit_array_t := (others => '0');
signal right_m_tdata  : sample_array_t := (others => (others => '0'));

signal left_s_tvalid : bit_array_t := (others => '0');
signal left_s_tready : bit_array_t := (others => '0');
signal left_s_tdata  : sample_array_t := (others => (others => '0'));
signal left_m_tvalid : bit_array_t := (others => '0');
signal left_m_tready : bit_array_t := (others => '0');
signal left_m_tdata  : sample_array_t := (others => (others => '0'));

signal right_all_ready : std_logic;
signal left_all_ready  : std_logic;
signal filtered_ready  : std_logic;
signal bypass_active   : std_logic;
signal input_sample    : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);

signal right_pending : std_logic := '0';
signal left_pending  : std_logic := '0';
signal right_hold    : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');
signal left_hold     : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0) := (others => '0');

signal selected_right_valid : std_logic;
signal selected_left_valid  : std_logic;
signal selected_right_data  : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);
signal selected_left_data   : std_logic_vector(AUDIO_DATA_WIDTH-1 downto 0);

signal output_state : output_state_t := OUT_IDLE;

signal s_ready_s : std_logic;
signal filtered_output_word : std_logic_vector(C_AXI_STREAM_DATA_WIDTH-1 downto 0);

begin

----------------------------------------------------------------------------
-- Single-clock AXI Stream design. In the block design, both AXIS clocks should
-- be tied to the same 125 MHz fabric clock.
----------------------------------------------------------------------------
axis_clk    <= s00_axis_aclk;
axis_resetn <= s00_axis_aresetn;

input_sample <= s00_axis_tdata(AUDIO_DATA_WIDTH-1 downto 0);

right_all_ready <= right_s_tready(0) and right_s_tready(1) and
                   right_s_tready(2) and right_s_tready(3);
left_all_ready  <= left_s_tready(0) and left_s_tready(1) and
                   left_s_tready(2) and left_s_tready(3);

filtered_ready <= right_all_ready and (not right_pending) when expect_left = '0' else
                  left_all_ready  and (not left_pending);

bypass_active <= '1' when filter_enable_sync = '0' and
                          output_state = OUT_IDLE and
                          right_pending = '0' and
                          left_pending = '0' else '0';

s_ready_s <= m00_axis_tready when bypass_active = '1' else
             filtered_ready  when filter_enable_sync = '1' else
             '0';

s00_axis_tready <= s_ready_s;

m00_axis_tstrb <= (others => '1');

m00_axis_tvalid <= s00_axis_tvalid when bypass_active = '1' else
                   '1' when output_state = OUT_SEND_RIGHT or
                            output_state = OUT_SEND_LEFT else
                   '0';

m00_axis_tdata <= s00_axis_tdata when bypass_active = '1' else
                  filtered_output_word;

m00_axis_tlast <= s00_axis_tlast when bypass_active = '1' else
                  '1' when output_state = OUT_SEND_LEFT else
                  '0';

filtered_output_word <= std_logic_vector(resize(signed(right_hold), C_AXI_STREAM_DATA_WIDTH))
                        when output_state = OUT_SEND_RIGHT else
                        std_logic_vector(resize(signed(left_hold), C_AXI_STREAM_DATA_WIDTH));

----------------------------------------------------------------------------
-- Synchronize switch controls into the AXI clock domain.
----------------------------------------------------------------------------
sync_controls : process(axis_clk)
begin
    if rising_edge(axis_clk) then
        if axis_resetn = '0' then
            filter_select_meta <= (others => '0');
            filter_select_sync <= (others => '0');
            filter_enable_meta <= '0';
            filter_enable_sync <= '0';
        else
            filter_select_meta <= filter_select_i;
            filter_select_sync <= filter_select_meta;
            filter_enable_meta <= filter_enable_i;
            filter_enable_sync <= filter_enable_meta;
        end if;
    end if;
end process sync_controls;

----------------------------------------------------------------------------
-- Input beat tracker. The stream is expected to alternate right, then left.
----------------------------------------------------------------------------
track_input_channel : process(axis_clk)
begin
    if rising_edge(axis_clk) then
        if axis_resetn = '0' then
            expect_left <= '0';
        elsif s00_axis_tvalid = '1' and s_ready_s = '1' then
            if bypass_active = '0' and filter_enable_sync = '1' then
                if expect_left = '0' and s00_axis_tlast = '1' then
                    assert false report "AXI FIR wrapper saw TLAST on right sample" severity warning;
                elsif expect_left = '1' and s00_axis_tlast = '0' then
                    assert false report "AXI FIR wrapper missed TLAST on left sample" severity warning;
                end if;
            end if;

            expect_left <= not expect_left;
        end if;
    end if;
end process track_input_channel;

----------------------------------------------------------------------------
-- Broadcast the accepted right/left sample to all filters in that channel.
----------------------------------------------------------------------------
gen_filter_inputs : for i in 0 to 3 generate
begin
    right_s_tvalid(i) <= s00_axis_tvalid and s_ready_s and filter_enable_sync
                         when expect_left = '0' else '0';
    left_s_tvalid(i)  <= s00_axis_tvalid and s_ready_s and filter_enable_sync
                         when expect_left = '1' else '0';

    right_s_tdata(i) <= input_sample;
    left_s_tdata(i)  <= input_sample;
end generate gen_filter_inputs;

----------------------------------------------------------------------------
-- Only the currently selected FIR output needs backpressure. Unselected
-- outputs are drained so their pipelines stay warm.
----------------------------------------------------------------------------
right_m_tready(0) <= not right_pending when filter_select_sync = "00" else '1';
right_m_tready(1) <= not right_pending when filter_select_sync = "01" else '1';
right_m_tready(2) <= not right_pending when filter_select_sync = "10" else '1';
right_m_tready(3) <= not right_pending when filter_select_sync = "11" else '1';

left_m_tready(0) <= not left_pending when filter_select_sync = "00" else '1';
left_m_tready(1) <= not left_pending when filter_select_sync = "01" else '1';
left_m_tready(2) <= not left_pending when filter_select_sync = "10" else '1';
left_m_tready(3) <= not left_pending when filter_select_sync = "11" else '1';

with filter_select_sync select selected_right_valid <=
    right_m_tvalid(0) when "00",
    right_m_tvalid(1) when "01",
    right_m_tvalid(2) when "10",
    right_m_tvalid(3) when others;

with filter_select_sync select selected_left_valid <=
    left_m_tvalid(0) when "00",
    left_m_tvalid(1) when "01",
    left_m_tvalid(2) when "10",
    left_m_tvalid(3) when others;

with filter_select_sync select selected_right_data <=
    right_m_tdata(0) when "00",
    right_m_tdata(1) when "01",
    right_m_tdata(2) when "10",
    right_m_tdata(3) when others;

with filter_select_sync select selected_left_data <=
    left_m_tdata(0) when "00",
    left_m_tdata(1) when "01",
    left_m_tdata(2) when "10",
    left_m_tdata(3) when others;

----------------------------------------------------------------------------
-- Capture selected FIR outputs and re-emit a two-beat stereo AXI packet.
----------------------------------------------------------------------------
output_control : process(axis_clk)
begin
    if rising_edge(axis_clk) then
        if axis_resetn = '0' then
            right_pending <= '0';
            left_pending  <= '0';
            right_hold    <= (others => '0');
            left_hold     <= (others => '0');
            output_state  <= OUT_IDLE;
        else
            if filter_enable_sync = '1' and selected_right_valid = '1' and right_pending = '0' then
                right_hold    <= selected_right_data;
                right_pending <= '1';
            end if;

            if filter_enable_sync = '1' and selected_left_valid = '1' and left_pending = '0' then
                left_hold    <= selected_left_data;
                left_pending <= '1';
            end if;

            case output_state is
                when OUT_IDLE =>
                    if right_pending = '1' and left_pending = '1' then
                        output_state <= OUT_SEND_RIGHT;
                    end if;

                when OUT_SEND_RIGHT =>
                    if m00_axis_tready = '1' then
                        right_pending <= '0';
                        output_state  <= OUT_SEND_LEFT;
                    end if;

                when OUT_SEND_LEFT =>
                    if m00_axis_tready = '1' then
                        left_pending <= '0';
                        output_state <= OUT_IDLE;
                    end if;
            end case;
        end if;
    end if;
end process output_control;

----------------------------------------------------------------------------
-- FIR IP instances. Each filter is instantiated once for right and once for
-- left, as required by the stereo stream.
----------------------------------------------------------------------------
right_lpf_inst : fir_compiler_0
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => right_s_tvalid(0),
        s_axis_data_tready => right_s_tready(0),
        s_axis_data_tdata  => right_s_tdata(0),
        m_axis_data_tvalid => right_m_tvalid(0),
        m_axis_data_tready => right_m_tready(0),
        m_axis_data_tdata  => right_m_tdata(0)
    );

left_lpf_inst : fir_compiler_0
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => left_s_tvalid(0),
        s_axis_data_tready => left_s_tready(0),
        s_axis_data_tdata  => left_s_tdata(0),
        m_axis_data_tvalid => left_m_tvalid(0),
        m_axis_data_tready => left_m_tready(0),
        m_axis_data_tdata  => left_m_tdata(0)
    );

right_hpf_inst : fir_compiler_1
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => right_s_tvalid(1),
        s_axis_data_tready => right_s_tready(1),
        s_axis_data_tdata  => right_s_tdata(1),
        m_axis_data_tvalid => right_m_tvalid(1),
        m_axis_data_tready => right_m_tready(1),
        m_axis_data_tdata  => right_m_tdata(1)
    );

left_hpf_inst : fir_compiler_1
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => left_s_tvalid(1),
        s_axis_data_tready => left_s_tready(1),
        s_axis_data_tdata  => left_s_tdata(1),
        m_axis_data_tvalid => left_m_tvalid(1),
        m_axis_data_tready => left_m_tready(1),
        m_axis_data_tdata  => left_m_tdata(1)
    );

right_bpf_inst : fir_compiler_2
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => right_s_tvalid(2),
        s_axis_data_tready => right_s_tready(2),
        s_axis_data_tdata  => right_s_tdata(2),
        m_axis_data_tvalid => right_m_tvalid(2),
        m_axis_data_tready => right_m_tready(2),
        m_axis_data_tdata  => right_m_tdata(2)
    );

left_bpf_inst : fir_compiler_2
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => left_s_tvalid(2),
        s_axis_data_tready => left_s_tready(2),
        s_axis_data_tdata  => left_s_tdata(2),
        m_axis_data_tvalid => left_m_tvalid(2),
        m_axis_data_tready => left_m_tready(2),
        m_axis_data_tdata  => left_m_tdata(2)
    );

right_bsf_inst : fir_compiler_3
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => right_s_tvalid(3),
        s_axis_data_tready => right_s_tready(3),
        s_axis_data_tdata  => right_s_tdata(3),
        m_axis_data_tvalid => right_m_tvalid(3),
        m_axis_data_tready => right_m_tready(3),
        m_axis_data_tdata  => right_m_tdata(3)
    );

left_bsf_inst : fir_compiler_3
    port map (
        aclk               => axis_clk,
        s_axis_data_tvalid => left_s_tvalid(3),
        s_axis_data_tready => left_s_tready(3),
        s_axis_data_tdata  => left_s_tdata(3),
        m_axis_data_tvalid => left_m_tvalid(3),
        m_axis_data_tready => left_m_tready(3),
        m_axis_data_tdata  => left_m_tdata(3)
    );

end Behavioral;
