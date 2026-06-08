----------------------------------------------------------------------------
--  Lab 2: AXI Stream FIFO and DMA
----------------------------------------------------------------------------
--  ENGS 128 
--	Author: Kendall Farnham
----------------------------------------------------------------------------
--	Description: AXI Stream FIFO Controller/Responder Interface 
----------------------------------------------------------------------------
-- Library Declarations
library ieee;
use ieee.std_logic_1164.all;
----------------------------------------------------------------------------
-- Entity definition
entity axis_fifo is
	generic (
		DATA_WIDTH	: integer	:= 32;
		FIFO_DEPTH	: integer	:= 1024
	);
	port (
	
		-- Ports of Axi Responder Bus Interface S00_AXIS
		s00_axis_aclk     : in std_logic;
		s00_axis_aresetn  : in std_logic;
		s00_axis_tready   : out std_logic;
		s00_axis_tdata	  : in std_logic_vector(DATA_WIDTH-1 downto 0);
		s00_axis_tstrb    : in std_logic_vector((DATA_WIDTH/8)-1 downto 0);
		s00_axis_tlast    : in std_logic;
		s00_axis_tvalid   : in std_logic;
		-- Ports of Axi Controller Bus Interface M00_AXIS
		m00_axis_aclk     : in std_logic;
		m00_axis_aresetn  : in std_logic;
		m00_axis_tvalid   : out std_logic;
		m00_axis_tdata    : out std_logic_vector(DATA_WIDTH-1 downto 0);
		m00_axis_tstrb    : out std_logic_vector((DATA_WIDTH/8)-1 downto 0);
		m00_axis_tlast    : out std_logic;
		m00_axis_tready   : in std_logic
	);
end axis_fifo;
----------------------------------------------------------------------------
-- Architecture Definition 
architecture Behavioral of axis_fifo is
----------------------------------------------------------------------------
-- Signals
----------------------------------------------------------------------------  
    -- Single clock / reset domain (both AXIS interfaces share the 125 MHz fabric clk)
    signal fifo_clk    : std_logic;
    signal fifo_reset  : std_logic;
    
    -- FIFO control & status
    signal wr_en       : std_logic;
    signal rd_en       : std_logic;
    signal full        : std_logic;
    signal empty       : std_logic;
    signal wr_payload  : std_logic_vector(DATA_WIDTH downto 0);
    signal rd_payload  : std_logic_vector(DATA_WIDTH downto 0);
    
----------------------------------------------------------------------------
-- Component Declarations
----------------------------------------------------------------------------  
component fifo is
    Generic (
		FIFO_DEPTH : integer := FIFO_DEPTH;
        DATA_WIDTH : integer := DATA_WIDTH);
    Port ( 
        clk_i       : in std_logic;
        reset_i     : in std_logic;
        
        -- Write channel
        wr_en_i     : in std_logic;
        wr_data_i   : in std_logic_vector(DATA_WIDTH-1 downto 0);
        
        -- Read channel
        rd_en_i     : in std_logic;
        rd_data_o   : out std_logic_vector(DATA_WIDTH-1 downto 0);
        
        -- Status flags
        empty_o         : out std_logic;
        full_o          : out std_logic);   
end component fifo;
----------------------------------------------------------------------------
begin
----------------------------------------------------------------------------
-- Component Instantiations
----------------------------------------------------------------------------   

    -- Both AXIS interfaces share the same fabric clock for this lab.
    -- Pick s00_axis_aclk arbitrarily; m00_axis_aclk is wired to the same
    -- net at the block-design level. Same for aresetn.
    fifo_clk   <= s00_axis_aclk;
    fifo_reset <= not s00_axis_aresetn;     -- AXI reset is active-low; FIFO is active-high
    
    fifo_inst : fifo
        generic map (
            FIFO_DEPTH => FIFO_DEPTH,
            DATA_WIDTH => DATA_WIDTH + 1
        )
        port map (
            clk_i     => fifo_clk,
            reset_i   => fifo_reset,
            
            wr_en_i   => wr_en,
            wr_data_i => wr_payload,
            
            rd_en_i   => rd_en,
            rd_data_o => rd_payload,
            
            empty_o   => empty,
            full_o    => full
        );

----------------------------------------------------------------------------
-- Logic
----------------------------------------------------------------------------  

    -- ---------- Receiver / Responder side (data flowing INTO the FIFO) ----------
    -- Ready to accept whenever the FIFO has room.
    s00_axis_tready <= not full;
    
    -- A write happens this cycle iff the producer is presenting valid data
    -- AND we have room. (tvalid AND tready == transfer this beat.)
    wr_en <= s00_axis_tvalid and (not full);
    
    -- Keep TLAST with the data beat as passive metadata.
    wr_payload(DATA_WIDTH) <= s00_axis_tlast;
    wr_payload(DATA_WIDTH-1 downto 0) <= s00_axis_tdata;
    
    -- ---------- Controller / Transmitter side (data flowing OUT of the FIFO) ----------
    -- We have valid data on rd_data_o whenever the FIFO is not empty
    -- (first-word fall-through: rd_data_o is combinational from rp).
    m00_axis_tvalid <= not empty;
    m00_axis_tdata  <= rd_payload(DATA_WIDTH-1 downto 0);
    
    -- Pop the FIFO this cycle iff the consumer accepts AND we have data.
    rd_en <= m00_axis_tready and (not empty);
    
    -- Sideband signals: every byte valid; TLAST is preserved with each beat.
    m00_axis_tstrb <= (others => '1');
    m00_axis_tlast <= rd_payload(DATA_WIDTH);
    
end Behavioral;
