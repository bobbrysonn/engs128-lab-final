library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity effect_control_axi is
    generic (
        C_S00_AXI_DATA_WIDTH : integer := 32;
        C_S00_AXI_ADDR_WIDTH : integer := 5
    );
    port (
        fir_enable_o          : out std_logic;
        fir_select_o          : out std_logic_vector(1 downto 0);
        effect_select_o       : out std_logic_vector(2 downto 0);
        global_effect_enable_o: out std_logic;
        gain_q2_14_o          : out std_logic_vector(31 downto 0);
        clip_threshold_o      : out std_logic_vector(23 downto 0);
        delay_samples_o       : out std_logic_vector(15 downto 0);
        wet_mix_q1_15_o       : out std_logic_vector(15 downto 0);
        feedback_q1_15_o      : out std_logic_vector(15 downto 0);

        s00_axi_aclk    : in std_logic;
        s00_axi_aresetn : in std_logic;
        s00_axi_awaddr  : in std_logic_vector(C_S00_AXI_ADDR_WIDTH-1 downto 0);
        s00_axi_awprot  : in std_logic_vector(2 downto 0);
        s00_axi_awvalid : in std_logic;
        s00_axi_awready : out std_logic;
        s00_axi_wdata   : in std_logic_vector(C_S00_AXI_DATA_WIDTH-1 downto 0);
        s00_axi_wstrb   : in std_logic_vector((C_S00_AXI_DATA_WIDTH/8)-1 downto 0);
        s00_axi_wvalid  : in std_logic;
        s00_axi_wready  : out std_logic;
        s00_axi_bresp   : out std_logic_vector(1 downto 0);
        s00_axi_bvalid  : out std_logic;
        s00_axi_bready  : in std_logic;
        s00_axi_araddr  : in std_logic_vector(C_S00_AXI_ADDR_WIDTH-1 downto 0);
        s00_axi_arprot  : in std_logic_vector(2 downto 0);
        s00_axi_arvalid : in std_logic;
        s00_axi_arready : out std_logic;
        s00_axi_rdata   : out std_logic_vector(C_S00_AXI_DATA_WIDTH-1 downto 0);
        s00_axi_rresp   : out std_logic_vector(1 downto 0);
        s00_axi_rvalid  : out std_logic;
        s00_axi_rready  : in std_logic
    );
end effect_control_axi;

architecture Behavioral of effect_control_axi is
    constant ADDR_LSB : integer := 2;
    constant N_REGS   : integer := 5;

    type reg_array_t is array (0 to N_REGS-1) of std_logic_vector(31 downto 0);
    signal regs : reg_array_t := (
        0 => x"00000000",
        1 => x"00004000",
        2 => x"007FFFFF",
        3 => x"00001200",
        4 => x"00000000"
    );

    signal axi_awready_s : std_logic := '0';
    signal axi_wready_s  : std_logic := '0';
    signal axi_bvalid_s  : std_logic := '0';
    signal axi_arready_s : std_logic := '0';
    signal axi_rvalid_s  : std_logic := '0';
    signal axi_rdata_s   : std_logic_vector(31 downto 0) := (others => '0');
    signal awaddr_latched: std_logic_vector(C_S00_AXI_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal araddr_latched: std_logic_vector(C_S00_AXI_ADDR_WIDTH-1 downto 0) := (others => '0');
begin
    s00_axi_awready <= axi_awready_s;
    s00_axi_wready  <= axi_wready_s;
    s00_axi_bvalid  <= axi_bvalid_s;
    s00_axi_bresp   <= "00";
    s00_axi_arready <= axi_arready_s;
    s00_axi_rvalid  <= axi_rvalid_s;
    s00_axi_rresp   <= "00";
    s00_axi_rdata   <= axi_rdata_s;

    fir_enable_o           <= regs(0)(0);
    fir_select_o           <= regs(0)(2 downto 1);
    effect_select_o        <= regs(0)(5 downto 3);
    global_effect_enable_o <= regs(0)(8);
    gain_q2_14_o           <= regs(1);
    clip_threshold_o       <= regs(2)(23 downto 0);
    delay_samples_o        <= regs(3)(15 downto 0);
    wet_mix_q1_15_o        <= regs(4)(15 downto 0);
    feedback_q1_15_o       <= regs(4)(31 downto 16);

    write_proc : process(s00_axi_aclk)
        variable reg_index : integer;
    begin
        if rising_edge(s00_axi_aclk) then
            if s00_axi_aresetn = '0' then
                regs <= (
                    0 => x"00000000",
                    1 => x"00004000",
                    2 => x"007FFFFF",
                    3 => x"00001200",
                    4 => x"00000000"
                );
                axi_awready_s <= '0';
                axi_wready_s  <= '0';
                axi_bvalid_s  <= '0';
                awaddr_latched <= (others => '0');
            else
                axi_awready_s <= '0';
                axi_wready_s  <= '0';

                if axi_awready_s = '0' and axi_wready_s = '0' and
                   s00_axi_awvalid = '1' and s00_axi_wvalid = '1' and
                   axi_bvalid_s = '0' then
                    axi_awready_s <= '1';
                    axi_wready_s  <= '1';
                    awaddr_latched <= s00_axi_awaddr;
                    reg_index := to_integer(unsigned(s00_axi_awaddr(ADDR_LSB+2 downto ADDR_LSB)));
                    if reg_index < N_REGS then
                        for i in 0 to (C_S00_AXI_DATA_WIDTH/8)-1 loop
                            if s00_axi_wstrb(i) = '1' then
                                regs(reg_index)(i*8+7 downto i*8) <= s00_axi_wdata(i*8+7 downto i*8);
                            end if;
                        end loop;
                    end if;
                    axi_bvalid_s <= '1';
                elsif axi_bvalid_s = '1' and s00_axi_bready = '1' then
                    axi_bvalid_s <= '0';
                end if;
            end if;
        end if;
    end process;

    read_proc : process(s00_axi_aclk)
        variable reg_index : integer;
    begin
        if rising_edge(s00_axi_aclk) then
            if s00_axi_aresetn = '0' then
                axi_arready_s <= '0';
                axi_rvalid_s  <= '0';
                axi_rdata_s   <= (others => '0');
                araddr_latched <= (others => '0');
            else
                axi_arready_s <= '0';
                if axi_arready_s = '0' and s00_axi_arvalid = '1' and axi_rvalid_s = '0' then
                    axi_arready_s <= '1';
                    araddr_latched <= s00_axi_araddr;
                    reg_index := to_integer(unsigned(s00_axi_araddr(ADDR_LSB+2 downto ADDR_LSB)));
                    if reg_index < N_REGS then
                        axi_rdata_s <= regs(reg_index);
                    else
                        axi_rdata_s <= (others => '0');
                    end if;
                    axi_rvalid_s <= '1';
                elsif axi_rvalid_s = '1' and s00_axi_rready = '1' then
                    axi_rvalid_s <= '0';
                end if;
            end if;
        end if;
    end process;
end Behavioral;
