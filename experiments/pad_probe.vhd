-- Exercise the unmodified byte-level pad state machine, including both ports.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.pJoypad.all;

entity pad_probe is end entity;

architecture test of pad_probe is
  constant idle : joypad_t := (
    Analog1X | Analog1Y | Analog2X | Analog2Y => (others => '0'), others => '0');
  signal clk, action, selected, valid, reply_ack : std_logic := '0';
  signal reset : std_logic := '1';
  signal tx, rx : std_logic_vector(7 downto 0) := (others => '0');
  signal feedback : std_logic_vector(15 downto 0);
  signal modes : std_logic_vector(1 downto 0);
  signal first, second : joypad_t := idle;
  signal target : integer range 0 to 1 := 0;
begin
  clk <= not clk after 5 ns;
  pad : entity work.joypad_pad port map(
    clk1x => clk, ce => '1', reset => reset, DSAltSwitchMode => '0',
    isMultitap => '0', multitapDigital => '0', multitapAnalog => '0',
    joypad1 => first, joypad2 => second, joypad3 => idle, joypad4 => idle,
    joypad1_rumble => feedback, joypad2_rumble => open, joypad3_rumble => open,
    joypad4_rumble => open, neGconRumble => '0', padMode => modes, portNr => target,
    isPal => '0', selected => selected, actionNext => action, transmitting => '1',
    transmitValue => tx, isActive => open, slotIdle => '1', receiveValid => valid,
    receiveBuffer => rx, ack => reply_ack, MouseEvent => '0', MouseLeft => '0',
    MouseRight => '0', MouseX => (others => '0'), MouseY => (others => '0'),
    GunX => (others => '0'), GunY_scanlines => (others => '0'), GunAimOffscreen => '0',
    JustifierIrqEnable => open, ss_in => x"00000FF0", ss_out => open);

  process
    -- First byte at the left of each hex literal, final response without ACK.
    procedure poll(request, expected : std_logic_vector) is
      alias send : std_logic_vector(0 to request'length-1) is request;
      alias reply : std_logic_vector(0 to expected'length-1) is expected;
      variable check_ack : std_logic;
    begin
      assert send'length = reply'length and send'length mod 8 = 0 severity failure;
      selected <= '1';
      for i in 0 to send'length / 8 - 1 loop
        for gap in 1 to 5 loop wait until falling_edge(clk); end loop;
        tx <= send(8*i to 8*i+7);
        action <= '1';
        wait until falling_edge(clk);
        action <= '0';
        if i = send'length / 8 - 1 then check_ack := '0'; else check_ack := '1'; end if;
        assert valid = '1' and reply_ack = check_ack and rx = reply(8*i to 8*i+7)
          report "Poll " & to_hstring(send) & ", byte " & integer'image(i) &
            " received " & to_hstring(rx) & ", expected " & to_hstring(reply(8*i to 8*i+7))
          severity failure;
      end loop;
      selected <= '0';
      wait for 40 ns;
    end procedure;
    procedure toggle is
    begin
      wait until falling_edge(clk);
      first.ToggleDS <= '1';
      wait until falling_edge(clk);
      first.ToggleDS <= '0';
    end procedure;
  begin
    first.PadPortEnable <= '1';
    first.PadPortDigital <= '1';
    first.KeyUp <= '1';
    first.KeyStart <= '1';
    first.KeyCross <= '1';
    second.PadPortEnable <= '1';
    second.PadPortDigital <= '1';
    second.KeyLeft <= '1';
    second.KeyCircle <= '1';
    wait for 100 ns;
    reset <= '0';
    poll(x"0142000000", x"FF415AE7BF");
    target <= 1;
    poll(x"0142000000", x"FF415A7FDF");
    report "Digital ports passed: Up/Start/Cross and Left/Circle";
    target <= 0;
    first.PadPortDigital <= '0';
    first.PadPortDS <= '1';
    first.Analog2X <= to_signed(-128, 8);
    first.Analog2Y <= to_signed(127, 8);
    first.Analog1X <= to_signed(-64, 8);
    first.Analog1Y <= to_signed(32, 8);
    poll(x"0142000000", x"FF415AE7BF");
    toggle;
    poll(x"014200000000000000", x"FF735AE7BF00FF38A4");
    assert modes = "01" severity failure;
    report "DualShock 41 to 73, RX/RY/LX/LY = 00 FF 38 A4";
    poll(x"014300010000000000", x"FF735AE7BF00FF38A4");
    poll(x"014400010300000000", x"FFF35A000000000000");
    poll(x"014D000001FFFFFFFF", x"FFF35AFFFFFFFFFFFF");
    poll(x"014300000000000000", x"FFF35A000000000000");
    toggle;
    poll(x"01420001B000000000", x"FF735AE7BF00FF38A4");
    assert modes = "01" and feedback = x"B0FF"
      report "Unexpected feedback: " & to_hstring(feedback) severity failure;
    poll(x"014200000000000000", x"FF735AE7BF00FF38A4");
    assert feedback = x"0000" severity failure;
    report "Configuration F3, analog lock and rumble B0FF to 0000 passed";
    std.env.finish;
  end process;
end architecture;
