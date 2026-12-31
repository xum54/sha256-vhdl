-- File format per line: expected digest, byte count, separate end flag,
-- followed by space-separated hex bytes.
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;

entity sha256_stream_tb is
  generic (VECTOR_FILE : string := "sim/sha256_vectors.txt";
           SHOW_DIGEST : boolean := false);
end entity;

architecture sim of sha256_stream_tb is
  signal clk, rst, in_valid, in_last, digest_ready : std_logic := '0';
  signal in_data : std_logic_vector(7 downto 0) := (others => '0');
  signal in_ready, digest_valid : std_logic;
  signal digest : std_logic_vector(255 downto 0);
begin
  clk <= not clk after 5 ns;
  dut : entity work.sha256_stream
    port map (clk => clk, rst => rst, in_data => in_data, in_valid => in_valid,
              in_last => in_last, in_ready => in_ready, digest => digest,
              digest_valid => digest_valid, digest_ready => digest_ready);

  stimulus : process
    file vectors : text open read_mode is VECTOR_FILE;
    variable row : line;
    variable expected : std_logic_vector(255 downto 0);
    variable octet : std_logic_vector(7 downto 0);
    variable size, separate_end, cases : natural := 0;

    procedure send(data : std_logic_vector(7 downto 0); valid, last : std_logic) is
    begin
      in_valid <= valid;
      in_last <= last;
      in_data <= data;
      for timeout in 0 to 80 loop
        wait until rising_edge(clk);
        assert digest_valid = '0' report "Premature result" severity failure;
        exit when in_ready = '1';
        assert timeout < 80 report "Input stalled" severity failure;
      end loop;
      wait until falling_edge(clk);
      in_valid <= '0';
      in_last <= '0';
    end procedure;
  begin
    rst <= '1';
    wait until falling_edge(clk);
    rst <= '0';
    -- Abort a full block in flight. No result should leak into case 1.
    for i in 1 to 64 loop
      send(x"AA", '1', '0');
    end loop;
    for i in 1 to 5 loop
      wait until falling_edge(clk);
    end loop;
    rst <= '1';
    wait until falling_edge(clk);
    rst <= '0';
    while not endfile(vectors) loop
      readline(vectors, row);
      hread(row, expected);
      read(row, size);
      read(row, separate_end);
      cases := cases + 1;
      for i in 1 to size loop
        hread(row, octet);
        if (i + cases) mod 13 = 0 then
          wait until falling_edge(clk);  -- gap between bytes
        end if;
        if i = size and separate_end = 0 then
          send(octet, '1', '1');
        else
          send(octet, '1', '0');
        end if;
      end loop;
      if size = 0 or separate_end = 1 then
        send(x"00", '0', '1');
      end if;
      for timeout in 0 to 240 loop
        wait until falling_edge(clk);
        assert in_ready = '0' report "Ready before digest consumed" severity failure;
        exit when digest_valid = '1';
        assert timeout < 240 report "Digest timed out" severity failure;
      end loop;
      assert digest = expected
        report "Case " & integer'image(cases) & ", bytes " & integer'image(size) &
               ", expected " & to_hstring(expected) & ", got " & to_hstring(digest)
        severity failure;
      if SHOW_DIGEST then
        report "RTL SHA-256 = " & to_hstring(digest);
      end if;
      for stall in 1 to 3 loop
        wait until falling_edge(clk);
        assert digest_valid = '1' and digest = expected and in_ready = '0'
          report "Result changed under backpressure" severity failure;
      end loop;
      digest_ready <= '1';
      wait until falling_edge(clk);
      digest_ready <= '0';
      assert digest_valid = '0' and in_ready = '1'
        report "Output handshake failed" severity failure;
    end loop;
    assert cases > 0 report "No vectors" severity failure;
    report "PASS stream, " & integer'image(cases) & " vectors";
    finish;
  end process;
end architecture;
