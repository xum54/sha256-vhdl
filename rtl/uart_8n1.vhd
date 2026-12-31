-- Full duplex, idle high, LSB first. No generated clocks.
library ieee;
use ieee.std_logic_1164.all;

entity uart_8n1 is
  generic (CLOCK_HZ : positive := 50000000; BAUD : positive := 115200);
  port (
    clk, rst, rx : in std_logic;
    tx : out std_logic;
    rx_data : out std_logic_vector(7 downto 0);
    rx_valid, rx_error : out std_logic;
    tx_data : in std_logic_vector(7 downto 0);
    tx_valid : in std_logic;
    tx_ready : out std_logic
  );
end entity;

architecture rtl of uart_8n1 is
  constant TICKS : positive := (CLOCK_HZ + BAUD/2)/BAUD;
  type rx_phase_t is (IDLE, START_BIT, DATA_BITS, STOP_BIT, WAIT_HIGH);
  signal phase : rx_phase_t;
  signal rx_meta, rx_sync : std_logic;
  signal rx_count, tx_count : natural range 0 to TICKS-1;
  signal rx_index : natural range 0 to 7;
  signal rx_shift : std_logic_vector(7 downto 0);
  signal tx_shift : std_logic_vector(9 downto 0);
  signal tx_bits : natural range 0 to 10;
begin
  assert TICKS >= 8 report "Insufficient clock rate for UART" severity failure;

  process(clk)
  begin
    if rising_edge(clk) then
      rx_meta <= rx;
      rx_sync <= rx_meta;
      rx_valid <= '0';
      rx_error <= '0';
      if rst = '1' then
        phase <= IDLE;
        rx_meta <= '1';
        rx_sync <= '1';
        rx_count <= 0;
        rx_index <= 0;
      else
        case phase is
          when IDLE =>
            if rx_sync = '0' then
              rx_count <= TICKS/2-1;
              phase <= START_BIT;
            end if;
          when WAIT_HIGH =>
            if rx_sync = '1' then phase <= IDLE; end if;
          when others =>
            if rx_count /= 0 then
              rx_count <= rx_count - 1;
            else
              rx_count <= TICKS-1;
              if phase = START_BIT then
                if rx_sync = '0' then
                  phase <= DATA_BITS;
                  rx_index <= 0;
                else
                  phase <= IDLE;
                end if;
              elsif phase = DATA_BITS then
                rx_shift(rx_index) <= rx_sync;
                if rx_index = 7 then
                  phase <= STOP_BIT;
                else
                  rx_index <= rx_index + 1;
                end if;
              elsif rx_sync = '1' then
                rx_data <= rx_shift;
                rx_valid <= '1';
                phase <= IDLE;
              else
                rx_error <= '1';
                phase <= WAIT_HIGH;
              end if;
            end if;
        end case;
      end if;
    end if;
  end process;

  tx <= '1' when rst = '1' else tx_shift(0);
  tx_ready <= '1' when tx_bits = 0 else '0';
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        tx_shift <= (others => '1');
        tx_bits <= 0;
        tx_count <= 0;
      elsif tx_bits = 0 then
        if tx_valid = '1' then
          tx_shift <= '1' & tx_data & '0';
          tx_bits <= 10;
          tx_count <= TICKS-1;
        end if;
      elsif tx_count = 0 then
        tx_shift <= '1' & tx_shift(9 downto 1);
        tx_count <= TICKS-1;
        tx_bits <= tx_bits - 1;
      else
        tx_count <= tx_count - 1;
      end if;
    end if;
  end process;
end architecture;
