----------------------------------------------------------------------------
--  Lab 2: AXI Stream FIFO and DMA
----------------------------------------------------------------------------
--  Description: AXI Stream packetizer for DMA S2MM recording
--
--  Passes input samples through unchanged, but replaces incoming TLAST with a
--  transfer-length TLAST for AXI DMA simple-mode S2MM transfers.
----------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

----------------------------------------------------------------------------
entity axis_dma_s2mm_packetizer is
    generic (
        DATA_WIDTH     : integer := 24;
        TRANSFER_BYTES : integer := 2400000
    );
    port (
        axis_aclk    : in  std_logic;
        axis_aresetn : in  std_logic;

        -- AXI Stream responder input: FIFO -> packetizer
        s00_axis_tready : out std_logic;
        s00_axis_tdata  : in  std_logic_vector(DATA_WIDTH-1 downto 0);
        s00_axis_tstrb  : in  std_logic_vector((DATA_WIDTH/8)-1 downto 0);
        s00_axis_tlast  : in  std_logic;
        s00_axis_tvalid : in  std_logic;

        -- AXI Stream controller output: packetizer -> DMA S2MM
        m00_axis_tvalid : out std_logic;
        m00_axis_tdata  : out std_logic_vector(DATA_WIDTH-1 downto 0);
        m00_axis_tstrb  : out std_logic_vector((DATA_WIDTH/8)-1 downto 0);
        m00_axis_tlast  : out std_logic;
        m00_axis_tready : in  std_logic
    );
end axis_dma_s2mm_packetizer;

----------------------------------------------------------------------------
architecture Behavioral of axis_dma_s2mm_packetizer is
----------------------------------------------------------------------------
constant BYTE_WIDTH : integer := DATA_WIDTH / 8;
constant BEATS_PER_PACKET : integer := TRANSFER_BYTES / BYTE_WIDTH;

signal axis_handshake : std_logic;
signal packet_last_beat : std_logic;
signal beat_count : integer range 0 to BEATS_PER_PACKET-1 := 0;

----------------------------------------------------------------------------
begin
----------------------------------------------------------------------------
-- Status signals
----------------------------------------------------------------------------
axis_handshake  <= s00_axis_tvalid and m00_axis_tready;
packet_last_beat <= '1' when beat_count = BEATS_PER_PACKET-1 else '0';

----------------------------------------------------------------------------
-- AXI Stream pass-through. Incoming TLAST is intentionally ignored because
-- the DMA S2MM channel needs packet termination at the programmed transfer
-- boundary, not every audio stereo frame.
----------------------------------------------------------------------------
s00_axis_tready <= m00_axis_tready;
m00_axis_tvalid <= s00_axis_tvalid;
m00_axis_tdata  <= s00_axis_tdata;
m00_axis_tstrb  <= s00_axis_tstrb;
m00_axis_tlast  <= packet_last_beat and s00_axis_tvalid;

----------------------------------------------------------------------------
-- Count accepted beats and assert TLAST on the final beat in each packet.
----------------------------------------------------------------------------
count_beats : process(axis_aclk)
begin
    if rising_edge(axis_aclk) then
        if axis_aresetn = '0' then
            beat_count <= 0;
        else
            if axis_handshake = '1' then
                if packet_last_beat = '1' then
                    beat_count <= 0;
                else
                    beat_count <= beat_count + 1;
                end if;
            end if;
        end if;
    end if;
end process count_beats;

----------------------------------------------------------------------------
end Behavioral;
