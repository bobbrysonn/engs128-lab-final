----------------------------------------------------------------------------
--  Lab 2: AXI Stream FIFO and DMA
----------------------------------------------------------------------------
--  Description: Testbench for DMA S2MM packetizer TLAST generation
----------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

----------------------------------------------------------------------------
entity tb_axis_dma_s2mm_packetizer is
end tb_axis_dma_s2mm_packetizer;

----------------------------------------------------------------------------
architecture testbench of tb_axis_dma_s2mm_packetizer is
----------------------------------------------------------------------------
constant DATA_WIDTH     : integer := 24;
constant TRANSFER_BYTES : integer := 12; -- 4 beats at 24 bits/beat.
constant CLOCK_PERIOD   : time := 8 ns;

signal clk     : std_logic := '0';
signal reset_n : std_logic := '1';

signal s_tready : std_logic;
signal s_tdata  : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
signal s_tstrb  : std_logic_vector((DATA_WIDTH/8)-1 downto 0) := (others => '1');
signal s_tlast  : std_logic := '0';
signal s_tvalid : std_logic := '0';

signal m_tvalid : std_logic;
signal m_tdata  : std_logic_vector(DATA_WIDTH-1 downto 0);
signal m_tstrb  : std_logic_vector((DATA_WIDTH/8)-1 downto 0);
signal m_tlast  : std_logic;
signal m_tready : std_logic := '0';

signal accepted_count : integer := 0;

----------------------------------------------------------------------------
begin
----------------------------------------------------------------------------
dut : entity work.axis_dma_s2mm_packetizer
    generic map (
        DATA_WIDTH     => DATA_WIDTH,
        TRANSFER_BYTES => TRANSFER_BYTES)
    port map (
        axis_aclk    => clk,
        axis_aresetn => reset_n,

        s00_axis_tready => s_tready,
        s00_axis_tdata  => s_tdata,
        s00_axis_tstrb  => s_tstrb,
        s00_axis_tlast  => s_tlast,
        s00_axis_tvalid => s_tvalid,

        m00_axis_tvalid => m_tvalid,
        m00_axis_tdata  => m_tdata,
        m00_axis_tstrb  => m_tstrb,
        m00_axis_tlast  => m_tlast,
        m00_axis_tready => m_tready);

----------------------------------------------------------------------------
clock_gen : process
begin
    clk <= '0';
    wait for CLOCK_PERIOD/2;
    loop
        clk <= not clk;
        wait for CLOCK_PERIOD/2;
    end loop;
end process clock_gen;

----------------------------------------------------------------------------
check_stream : process(clk)
begin
    if rising_edge(clk) then
        if reset_n = '0' then
            accepted_count <= 0;
        elsif s_tvalid = '1' and s_tready = '1' then
            accepted_count <= accepted_count + 1;

            assert m_tdata = s_tdata
                report "Packetizer changed TDATA"
                severity failure;

            if ((accepted_count + 1) mod 4) = 0 then
                assert m_tlast = '1'
                    report "Expected TLAST on packet boundary"
                    severity failure;
            else
                assert m_tlast = '0'
                    report "Unexpected TLAST before packet boundary"
                    severity failure;
            end if;
        end if;
    end if;
end process check_stream;

----------------------------------------------------------------------------
stimulus : process
begin
    reset_n <= '0';
    s_tvalid <= '0';
    m_tready <= '0';
    wait for CLOCK_PERIOD*4;
    reset_n <= '1';

    wait until rising_edge(clk);
    s_tvalid <= '1';
    m_tready <= '1';

    for beat_idx in 0 to 9 loop
        s_tdata <= std_logic_vector(to_unsigned(beat_idx, DATA_WIDTH));
        s_tlast <= not s_tlast; -- Prove incoming TLAST is ignored.
        wait until rising_edge(clk);
    end loop;

    s_tvalid <= '0';
    wait for CLOCK_PERIOD*4;
    assert false report "PASS: DMA S2MM packetizer TLAST generation verified" severity note;
    std.env.stop;
end process stimulus;

----------------------------------------------------------------------------
end testbench;
