-- SHA-256 compression, FIPS 180-4 section 6.2.2. Caller supplies padding.
-- Sample commands on rising edges in S_IDLE. init selects the IV even
-- when asserted together with start. Busy commands are ignored.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.sha256_pkg.all;

entity sha256_core is
  port (
    clk, rst    : in  std_logic;
    init, start : in  std_logic;
    block_in    : in  std_logic_vector(511 downto 0);
    ready, done : out std_logic;
    hash_out    : out std_logic_vector(255 downto 0)
  );
end entity;

architecture rtl of sha256_core is
  type phase_t is (S_IDLE, S_ROUND, S_FINALIZE);
  signal phase : phase_t;
  signal round_idx : natural range 0 to 63;
  signal chain, v : state_array_t;  -- v(0..7) = a,b,c,d,e,f,g,h
  signal w_window : word_array_t(0 to 15);
begin
  ready <= '1' when phase = S_IDLE else '0';
  pack_hash : for i in 0 to 7 generate
    hash_out(255-32*i downto 224-32*i) <= std_logic_vector(chain(i));
  end generate;

  process(clk)
    variable s0, s1, ch, maj, t1, t2 : word_t;
  begin
    if rising_edge(clk) then
      done <= '0';
      if rst = '1' then
        phase <= S_IDLE;
        chain <= H_INIT;
        round_idx <= 0;
        -- v and w_window are fully loaded before use, so need no reset.
      else
        case phase is
          when S_IDLE =>
            if init = '1' then
              chain <= H_INIT;
            end if;
            if start = '1' then
              if init = '1' then
                v <= H_INIT;
              else
                v <= chain;
              end if;
              for i in 0 to 15 loop
                w_window(i) <= unsigned(block_in(511-32*i downto 480-32*i));
              end loop;
              round_idx <= 0;
              phase <= S_ROUND;
            end if;

          when S_ROUND =>
            -- Consume W[t] from the old window while computing W[t+16].
            -- Stop generating after W[63], but keep shifting through round 62.
            if round_idx < 63 then
              for i in 0 to 14 loop
                w_window(i) <= w_window(i+1);
              end loop;
              if round_idx < 48 then
                s0 := rotr(w_window(1), 7) xor rotr(w_window(1), 18) xor shr(w_window(1), 3);
                s1 := rotr(w_window(14), 17) xor rotr(w_window(14), 19) xor shr(w_window(14), 10);
                w_window(15) <= (w_window(0) + s0) + (w_window(9) + s1);
              end if;
            end if;

            -- All operands are 32-bit unsigned, including intermediate sums.
            s1 := rotr(v(4), 6) xor rotr(v(4), 11) xor rotr(v(4), 25);
            ch := (v(4) and v(5)) xor ((not v(4)) and v(6));
            s0 := rotr(v(0), 2) xor rotr(v(0), 13) xor rotr(v(0), 22);
            maj := (v(0) and v(1)) xor (v(0) and v(2)) xor (v(1) and v(2));
            t1 := ((v(7) + w_window(0)) + (s1 + ch)) + K_CONST(round_idx);
            t2 := s0 + maj;
            v <= (t1 + t2, v(0), v(1), v(2), v(3) + t1, v(4), v(5), v(6));

            if round_idx = 63 then
              phase <= S_FINALIZE;
            else
              round_idx <= round_idx + 1;
            end if;

          when S_FINALIZE =>
            -- v now contains the registered outputs of round 63.
            for i in 0 to 7 loop
              chain(i) <= chain(i) + v(i);
            end loop;
            done <= '1';
            phase <= S_IDLE;
        end case;
      end if;
    end if;
  end process;
end architecture;
