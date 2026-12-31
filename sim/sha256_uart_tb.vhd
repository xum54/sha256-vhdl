-- Simulation only. Known answers from independent SHA-256 calculations.
-- Drive nominal UART timing, independent of the integer divider in the DUT.
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity sha256_uart_tb is end entity;

architecture sim of sha256_uart_tb is
  constant BIT_TIME : time := 1 sec / 115200;
  signal clk : std_logic := '0';
  signal rx : std_logic := '1';
  signal tx : std_logic;
begin
  clk <= not clk after 10 ns;
  dut : entity work.sha256_uart_top
    port map (clk_50 => clk, uart_rx => rx, uart_tx => tx);

  stimulus : process
    variable cases : natural := 0;
    procedure check_frame(request, expected : std_logic_vector) is
      alias req : std_logic_vector(0 to request'length-1) is request;
      alias resp : std_logic_vector(0 to expected'length-1) is expected;
      variable actual : std_logic_vector(7 downto 0);
    begin
      cases := cases + 1;
      for b in 0 to req'length/8-1 loop
        rx <= '0';
        wait for BIT_TIME;
        for k in 0 to 7 loop
          rx <= req(b*8 + 7-k);
          wait for BIT_TIME;
        end loop;
        rx <= '1';
        -- The full-duplex reply may start during the last stop bit.
        if b /= req'length/8-1 then wait for BIT_TIME; end if;
      end loop;
      for b in 0 to resp'length/8-1 loop
        wait until falling_edge(tx) for 2 ms;
        assert tx = '0' report "Response timeout" severity failure;
        wait for BIT_TIME/2;
        assert tx = '0' report "False start" severity failure;
        for k in 0 to 7 loop
          wait for BIT_TIME;
          actual(k) := tx;
        end loop;
        wait for BIT_TIME;
        assert tx = '1' report "Stop bit missing" severity failure;
        assert actual = resp(b*8 to b*8+7)
          report "Case " & integer'image(cases) & " byte " & integer'image(b) &
                 " expected " & to_hstring(resp(b*8 to b*8+7)) &
                 " got " & to_hstring(actual) severity failure;
      end loop;
      wait on tx for 2*BIT_TIME;
      assert tx = '1' report "Unexpected extra reply" severity failure;
      report "PASS UART case " & integer'image(cases);
    end procedure;
  begin
    wait for 1 us;
    assert tx = '1' report "Not idle after configuration" severity failure;
    wait on tx for 500 us;
    assert tx = '1' report "Unsolicited data before first command" severity failure;
    -- Reject a too-short start pulse and a frame with a missing stop bit.
    rx <= '0'; wait for BIT_TIME/4; rx <= '1'; wait for BIT_TIME;
    rx <= '0'; wait for 11*BIT_TIME; rx <= '1'; wait for 2*BIT_TIME;
    -- 1 pass(es), 3 bytes
    check_frame(x"A55A0000000100036162635BD8",
                x"5AA500BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD21C3");
    -- 2 pass(es), 3 bytes
    check_frame(x"A55A0000000200036162639538",
                x"5AA5004F8B42C22DD3729B519BA6F68D2DA7CC5B2D606D05DAED5AD5128CC03E6C635896F5");
    -- 10 pass(es), 3 bytes
    check_frame(x"A55A0000000A0003616263987A",
                x"5AA50010E286F907C0FE9F02CEA3864CBAEC04AE47E2C0A13B60473BC9968A4851B21906D8");
    -- 1 pass(es), 0 bytes
    check_frame(x"A55A0000000100003920",
                x"5AA500E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855C70C");
    -- 257 pass(es), 6 bytes
    check_frame(x"A55A00000101000600FFA55A0D0AE33F",
                x"5AA50033896AF558D0FCAF843C4DBAC5C26C7D58A05C3759B2CA3AAE38086BB9521F4FD7EF");
    -- 2 pass(es), 64 bytes
    check_frame(x"A55A00000002004078787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878787878394E",
                x"5AA5009B18AC92B17FFB1DB7A582D0BC46D5A173518E4AECF9F6AAE1601479E6FF4DD91AE6");
    -- 3 pass(es), 120 bytes
    check_frame(x"A55A00000003007879797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797979797917B2",
                x"5AA5007AB27747ECAC9075F375CBDBA88018E8E35D7F57AF9BE9B1CF09482F41C76740C686");
    -- 1 pass(es), 4 bytes, error 1
    check_frame(x"A55A0000000100046F6F7073ACFF",
                x"5AA50100000000000000000000000000000000000000000000000000000000000000003EE2");
    -- 0 pass(es), 3 bytes, error 2
    check_frame(x"A55A0000000000036162631E78",
                x"5AA5020000000000000000000000000000000000000000000000000000000000000000B8A7");
    -- 1 pass(es), 3 bytes
    check_frame(x"A55A0000000100036162635BD8",
                x"5AA500BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD21C3");
    wait on tx for 500 us;
    assert tx = '1' report "Unsolicited data after final response" severity failure;
    report "PASS all UART cases";
    finish;
  end process;
end architecture;
