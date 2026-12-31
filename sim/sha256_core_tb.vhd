-- Self-checking simulation only. Drive on falling edges and sample after
-- registered outputs and their concurrent assignments have settled.
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity sha256_core_tb is
end entity;

architecture sim of sha256_core_tb is
  constant PERIOD : time := 10 ns;
  constant ABC_BLOCK : std_logic_vector(511 downto 0) :=
    x"61626380" & std_logic_vector'(479 downto 64 => '0') & x"0000000000000018";
  constant ABC_HASH : std_logic_vector(255 downto 0) :=
    x"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
  constant IV : std_logic_vector(255 downto 0) :=
    x"6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19";
  signal clk, rst, init, start : std_logic := '0';
  signal ready, done : std_logic;
  signal block_in : std_logic_vector(511 downto 0) := (others => '0');
  signal hash_out : std_logic_vector(255 downto 0);
begin
  clk <= not clk after PERIOD / 2;
  dut : entity work.sha256_core
    port map (clk => clk, rst => rst, init => init, start => start,
              block_in => block_in, ready => ready, done => done, hash_out => hash_out);

  stimulus : process
    procedure tick is
    begin
      wait until rising_edge(clk);
      wait until falling_edge(clk);
    end procedure;

    procedure check_abc(simultaneous_init : std_logic) is
    begin
      assert ready = '1' and done = '0' report "Core unavailable" severity failure;
      init <= simultaneous_init;
      start <= '1';
      block_in <= ABC_BLOCK;
      tick;  -- edge N accepts the request
      init <= '0';
      start <= '0';
      block_in <= (others => '1');  -- must have captured all 512 bits
      assert ready = '0' and done = '0' and hash_out = IV
        report "Bad initial state" severity failure;
      for cycle in 1 to 64 loop
        -- A competing command in round 15 must have no effect.
        if cycle = 16 then
          init <= '1';
          start <= '1';
        else
          init <= '0';
          start <= '0';
        end if;
        tick;
        assert ready = '0' and done = '0' and hash_out = IV
          report "Unexpected output at cycle " & integer'image(cycle) severity failure;
      end loop;
      tick;  -- edge N+65 finalizes
      assert ready = '1' and done = '1' report "Missing done on N+65" severity failure;
      assert hash_out = ABC_HASH
        report "abc mismatch, got " & to_hstring(hash_out) severity failure;
      report "PASS abc = " & to_hstring(hash_out);
      tick;
      assert ready = '1' and done = '0' and hash_out = ABC_HASH
        report "done pulse or result hold failed" severity failure;
    end procedure;
  begin
    rst <= '1';
    tick;
    assert ready = '1' and done = '0' and hash_out = IV
      report "Reset failed" severity failure;
    rst <= '0';
    init <= '1';
    tick;
    check_abc('0');
    check_abc('1');  -- restart from IV despite the previous non-IV digest

    start <= '1';
    tick;
    start <= '0';
    tick;
    rst <= '1';
    tick;
    assert ready = '1' and done = '0' and hash_out = IV
      report "Busy reset failed" severity failure;
    rst <= '0';
    check_abc('0');
    finish;
  end process;
end architecture;
