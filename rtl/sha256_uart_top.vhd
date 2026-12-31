-- UART SHA-256 engine, VHDL-2008. All multi-byte fields are big endian.
-- Request: A5 5A | iterations (4) | length (2) | message | CRC16 (2).
-- Reply:   5A A5 | status (1) | digest (32) | CRC16 (2).
-- CRC-16/CCITT-FALSE covers the body only. One outstanding request.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sha256_uart_top is
  generic (
    CLOCK_HZ : positive := 50000000;
    BAUD     : positive := 115200
  );
  port (
    clk_50  : in  std_logic;
    uart_rx : in  std_logic;
    uart_tx : out std_logic
  );
end entity;

architecture rtl of sha256_uart_top is
  subtype byte_t is std_logic_vector(7 downto 0);
  subtype crc_t is unsigned(15 downto 0);
  function crc_next(c : crc_t; b : byte_t) return crc_t is
    variable v : crc_t := c;
    variable mix : std_logic;
  begin
    for i in 7 downto 0 loop
      mix := v(15) xor b(i);
      v := shift_left(v, 1);
      if mix = '1' then v := v xor x"1021"; end if;
    end loop;
    return v;
  end function;

  type state_t is (SYNC_A, SYNC_B, HEADER, PAYLOAD, CRC_HI, CRC_LO,
                   END_MESSAGE, WAIT_HASH, REHASH, REPLY);
  signal state : state_t;
  signal startup : std_logic_vector(15 downto 0) := (others => '0');
  signal rst, hash_reset, receiving : std_logic;
  signal rx_byte, tx_byte, hash_byte, status, check_hi : byte_t;
  signal rx_valid, rx_error, tx_ready, tx_valid : std_logic;
  signal hash_valid, hash_last, hash_ready, result_valid, result_ready : std_logic;
  signal result, shift_reg : std_logic_vector(255 downto 0);
  signal remaining : unsigned(31 downto 0);
  signal bytes_left : unsigned(15 downto 0);
  signal crc : crc_t;
  signal idx : natural range 0 to 36;
  constant GAP_LIMIT : positive := CLOCK_HZ / 10; -- 100 ms between RX bytes
  signal gap : natural range 0 to GAP_LIMIT;
begin
  -- Intel FPGA configuration initializes these registers to zero.
  -- Release the internal reset after 16 clocks and wait for a request.
  process(clk_50)
  begin
    if rising_edge(clk_50) then
      startup <= startup(14 downto 0) & '1';
    end if;
  end process;
  rst <= not startup(15);

  link : entity work.uart_8n1
    generic map (CLOCK_HZ => CLOCK_HZ, BAUD => BAUD)
    port map (clk => clk_50, rst => rst, rx => uart_rx, tx => uart_tx,
              rx_data => rx_byte, rx_valid => rx_valid, rx_error => rx_error,
              tx_data => tx_byte, tx_valid => tx_valid, tx_ready => tx_ready);

  -- No full-message RAM. At 115200 baud there are ~4340 clocks between
  -- bytes, far more than the 67 clocks needed to compress a full block.
  hash_reset <= '1' when rst = '1' or state = SYNC_A or state = REPLY else '0';
  hash_byte <= shift_reg(255 downto 248) when state = REHASH else rx_byte;
  hash_valid <= '1' when state = REHASH else
                rx_valid when state = PAYLOAD else '0';
  hash_last <= '1' when state = END_MESSAGE or (state = REHASH and idx = 31) else '0';
  result_ready <= '1' when state = WAIT_HASH else '0';

  engine : entity work.sha256_stream
    port map (clk => clk_50, rst => hash_reset, in_data => hash_byte,
              in_valid => hash_valid, in_last => hash_last, in_ready => hash_ready,
              digest => result, digest_valid => result_valid, digest_ready => result_ready);

  receiving <= '1' when state = SYNC_B or state = HEADER or state = PAYLOAD
                      or state = CRC_HI or state = CRC_LO else '0';
  tx_valid <= '1' when state = REPLY else '0';
  with idx select tx_byte <=
    x"5A" when 0, x"A5" when 1, status when 2,
    std_logic_vector(crc(15 downto 8)) when 35,
    std_logic_vector(crc(7 downto 0)) when 36,
    shift_reg(255 downto 248) when others;

  process(clk_50)
    procedure start_reply(code : byte_t; value : std_logic_vector(255 downto 0)) is
    begin
      status <= code;
      shift_reg <= value;
      crc <= x"FFFF";
      idx <= 0;
      state <= REPLY;
    end procedure;
  begin
    if rising_edge(clk_50) then
      if rst = '1' then
        state <= SYNC_A;
        idx <= 0;
        gap <= 0;
        crc <= x"FFFF";
        remaining <= (others => '0');
        bytes_left <= (others => '0');
      else
        if receiving = '0' or rx_valid = '1' or gap = GAP_LIMIT then
          gap <= 0;
        else
          gap <= gap + 1;
        end if;
        if receiving = '1' and (rx_error = '1' or gap = GAP_LIMIT) then
          -- Discard any partial message, including earlier compressed blocks.
          state <= SYNC_A;
        else
          case state is
            when SYNC_A =>
              if rx_valid = '1' and rx_byte = x"A5" then state <= SYNC_B; end if;
            when SYNC_B =>
              if rx_valid = '1' then
                if rx_byte = x"5A" then
                  idx <= 0;
                  crc <= x"FFFF";
                  remaining <= (others => '0');
                  bytes_left <= (others => '0');
                  state <= HEADER;
                elsif rx_byte /= x"A5" then
                  state <= SYNC_A;
                end if;
              end if;
            when HEADER =>
              if rx_valid = '1' then
                crc <= crc_next(crc, rx_byte);
                if idx < 4 then
                  remaining <= remaining(23 downto 0) & unsigned(rx_byte);
                else
                  bytes_left <= bytes_left(7 downto 0) & unsigned(rx_byte);
                end if;
                if idx = 5 then
                  if bytes_left(7 downto 0) = 0 and rx_byte = x"00" then
                    state <= CRC_HI;
                  else
                    state <= PAYLOAD;
                  end if;
                else
                  idx <= idx + 1;
                end if;
              end if;
            when PAYLOAD =>
              if rx_valid = '1' then
                if hash_ready = '0' then
                  state <= SYNC_A; -- unsupported clock/baud ratio
                else
                  crc <= crc_next(crc, rx_byte);
                  bytes_left <= bytes_left - 1;
                  if bytes_left = 1 then state <= CRC_HI; end if;
                end if;
              end if;
            when CRC_HI =>
              if rx_valid = '1' then
                check_hi <= rx_byte;
                state <= CRC_LO;
              end if;
            when CRC_LO =>
              if rx_valid = '1' then
                if (check_hi & rx_byte) /= std_logic_vector(crc) then
                  start_reply(x"01", (others => '0'));
                elsif remaining = 0 then
                  start_reply(x"02", (others => '0'));
                else
                  state <= END_MESSAGE;
                end if;
              end if;
            when END_MESSAGE =>
              -- A separate end marker handles empty and block-aligned input.
              if hash_ready = '1' then state <= WAIT_HASH; end if;
            when WAIT_HASH =>
              if result_valid = '1' then
                if remaining = 1 then
                  start_reply(x"00", result);
                else
                  remaining <= remaining - 1;
                  shift_reg <= result;
                  idx <= 0;
                  state <= REHASH;
                end if;
              end if;
            when REHASH =>
              -- Hash 32 raw bytes MSB first. sha256_stream restarts from
              -- the SHA-256 IV after each result handshake.
              if hash_ready = '1' then
                shift_reg <= shift_reg(247 downto 0) & x"00";
                if idx = 31 then
                  state <= WAIT_HASH;
                else
                  idx <= idx + 1;
                end if;
              end if;
            when REPLY =>
              if tx_ready = '1' then
                if idx >= 2 and idx <= 34 then crc <= crc_next(crc, tx_byte); end if;
                if idx >= 3 and idx <= 34 then
                  shift_reg <= shift_reg(247 downto 0) & x"00";
                end if;
                if idx = 36 then
                  state <= SYNC_A;
                else
                  idx <= idx + 1;
                end if;
              end if;
          end case;
        end if;
      end if;
    end if;
  end process;
end architecture;
