-- Byte-oriented SHA-256 with automatic padding and multi-block chaining.
-- At a rising edge with in_ready=1, accept a byte if in_valid=1 and
-- finish the message if in_last=1 (with or without a byte). For an empty
-- message assert in_last alone. Hold requests stable while stalled.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sha256_stream is
  port (
    clk, rst     : in  std_logic;
    in_data      : in  std_logic_vector(7 downto 0);
    in_valid     : in  std_logic;
    in_last      : in  std_logic;
    in_ready     : out std_logic;
    digest       : out std_logic_vector(255 downto 0);
    digest_valid : out std_logic;
    digest_ready : in  std_logic
  );
end entity;

architecture rtl of sha256_stream is
  type phase_t is (RECEIVE_BYTES, PAD_ONE, PAD_ZEROS, SUBMIT, WAIT_CORE, PRESENT);
  signal phase, resume_phase : phase_t;
  signal buf : std_logic_vector(511 downto 0);
  signal used : natural range 0 to 63;
  signal bit_count : unsigned(63 downto 0);
  signal first_block, launch, available, completed : std_logic;
begin
  in_ready <= '1' when phase = RECEIVE_BYTES and rst = '0' else '0';
  digest_valid <= '1' when phase = PRESENT and rst = '0' else '0';
  launch <= '1' when phase = SUBMIT and available = '1' else '0';

  compressor : entity work.sha256_core
    port map (clk => clk, rst => rst, init => first_block and launch,
              start => launch, block_in => buf, ready => available,
              done => completed, hash_out => digest);

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        phase <= RECEIVE_BYTES;
        used <= 0;
        bit_count <= (others => '0');
        first_block <= '1';
      else
        case phase is
          when RECEIVE_BYTES =>
            if in_valid = '1' then
              -- Shift the oldest byte toward bit 511. Every submitted
              -- block overwrites the full buffer, including padding.
              buf <= buf(503 downto 0) & in_data;
              bit_count <= bit_count + 8;
              if used = 63 then
                used <= 0;
                phase <= SUBMIT;
                if in_last = '1' then
                  resume_phase <= PAD_ONE;
                else
                  resume_phase <= RECEIVE_BYTES;
                end if;
              else
                used <= used + 1;
                if in_last = '1' then
                  phase <= PAD_ONE;
                end if;
              end if;
            elsif in_last = '1' then
              phase <= PAD_ONE;
            end if;

          when PAD_ONE =>
            buf <= buf(503 downto 0) & x"80";
            if used = 63 then
              used <= 0;
              phase <= SUBMIT;
              resume_phase <= PAD_ZEROS;
            else
              used <= used + 1;
              phase <= PAD_ZEROS;
            end if;

          when PAD_ZEROS =>
            if used = 56 then
              buf <= buf(447 downto 0) & std_logic_vector(bit_count);
              used <= 0;
              phase <= SUBMIT;
              resume_phase <= PRESENT;
            else
              buf <= buf(503 downto 0) & x"00";
              if used = 63 then
                used <= 0;
                phase <= SUBMIT;
                resume_phase <= PAD_ZEROS;
              else
                used <= used + 1;
              end if;
            end if;

          when SUBMIT =>
            if available = '1' then
              first_block <= '0';
              phase <= WAIT_CORE;
            end if;

          when WAIT_CORE =>
            if completed = '1' then
              phase <= resume_phase;
            end if;

          when PRESENT =>
            if digest_ready = '1' then
              first_block <= '1';
              bit_count <= (others => '0');
              phase <= RECEIVE_BYTES;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
