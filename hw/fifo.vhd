----------------------------------------------------------------------------------
-- Company: ENGS 128
-- Engineer: Bob Moriasi
-- 
-- Create Date: 04/20/2026 05:24:52 PM
-- Design Name: 
-- Module Name: fifo - Behavioral
-- Project Name: 
-- Target Devices: Zybo Z7-20
-- Tool Versions: 
-- Description: FIFO buffer with AXI stream valid signal
-- 
-- Dependencies: 
-- 
-- Revision:
-- Revision 0.01 - File Created
-- Revision 0.02 - Gated count/pointer updates on full/empty; unified
--                 write/read enables via do_write/do_read to prevent
--                 desync on simultaneous read+write at boundaries.
-- Additional Comments:
-- 
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
-- Uncomment the following library declaration if using
-- arithmetic functions with Signed or Unsigned values
use IEEE.NUMERIC_STD.ALL;
-- Uncomment the following library declaration if instantiating
-- any Xilinx leaf cells in this code.
--library UNISIM;
--use UNISIM.VComponents.all;

entity fifo is
    Generic ( 
        DATA_WIDTH  : integer := 32;
        FIFO_DEPTH  : integer := 1024
    );
    Port ( 
        clk_i       : in    STD_LOGIC;
        reset_i     : in    STD_LOGIC;
        
        -- Write channel
        wr_en_i     : in    STD_LOGIC;
        wr_data_i   : in    STD_LOGIC_VECTOR (DATA_WIDTH - 1 downto 0);
        
        -- Read channel
        rd_en_i     : in    STD_LOGIC;
        rd_data_o   : out   STD_LOGIC_VECTOR (DATA_WIDTH - 1 downto 0);
        
        -- Status flags
        empty_o     : out   STD_LOGIC;
        full_o      : out   STD_LOGIC
    );
end fifo;

architecture Behavioral of fifo is
    
    -- Storage
    type mem_t is array (0 to FIFO_DEPTH-1) of STD_LOGIC_VECTOR(DATA_WIDTH-1 downto 0);
    signal fifo_buf : mem_t := (others => (others => '0'));
    
    -- Pointers and occupancy
    signal rp, wp : integer range 0 to FIFO_DEPTH-1 := 0;
    signal cnt    : integer range 0 to FIFO_DEPTH   := 0;
    
    -- Status flags
    signal full, empty : STD_LOGIC;
    
    signal do_write, do_read : STD_LOGIC;
    
begin

    do_write <= '1' when wr_en_i = '1' and full  = '0' else '0';
    do_read  <= '1' when rd_en_i = '1' and empty = '0' else '0';

    control : process (clk_i) is
    begin
        if rising_edge(clk_i) then
        
            -- Reset
            if reset_i = '1' then
            
                cnt <= 0;
                wp  <= 0;
                rp  <= 0;
                
            else
                
                -- Track number of items
                if (do_write = '1' and do_read = '0') then
                    cnt <= cnt + 1;
                elsif (do_write = '0' and do_read = '1') then
                    cnt <= cnt - 1;
                end if;
                
                -- Write data & advance write pointer
                if (do_write = '1') then
                    fifo_buf(wp) <= wr_data_i;
                    if (wp = FIFO_DEPTH-1) then
                        wp <= 0;
                    else 
                        wp <= wp + 1;
                    end if;
                end if;
                
                -- Advance read pointer
                if (do_read = '1') then
                    if (rp = FIFO_DEPTH-1) then
                        rp <= 0;
                    else 
                        rp <= rp + 1;
                    end if;
                end if;
                
            end if; -- reset 
            
        end if; -- rising_edge
        
    end process control;
    
    rd_data_o <= fifo_buf(rp);
    
    full    <= '1' when cnt = FIFO_DEPTH    else '0';
    empty   <= '1' when cnt = 0             else '0';
    
    full_o  <= full;
    empty_o <= empty;
    
end Behavioral;
