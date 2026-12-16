-- Appended after the existing PSX GPU instantiation by readback.py.
-- Responses are generated directly from the lane index. No emulated VRAM.
  responder : process
    variable beats : natural;
    variable response : std_logic_vector(63 downto 0);
  begin
    busy <= '0';
    valid <= '0';
    wait until rd='1';
    wait until falling_edge(clk2x);
    busy <= '1';
    beats := to_integer(unsigned(burst));
    assert beats>0 and beats<7 severity failure;
    for k in 1 to 3 loop
      wait until rising_edge(clk2x);
      assert rd='1' and address_bus=x"0002000" and unsigned(burst)=beats
        report "Request changed while busy" severity failure;
    end loop;
    wait until falling_edge(clk2x);
    busy <= '0';
    wait until rising_edge(clk2x);
    assert rd='1' and address_bus=x"0002000" and unsigned(burst)=beats severity failure;
    requests <= requests+1;
    received <= beats;
    for k in 1 to 8 loop
      wait until falling_edge(clk2x);
      assert rd='0' severity failure;
    end loop;
    for i in 0 to beats-1 loop
      if i=1 then
        valid <= '0';
        for delay in 1 to 3 loop wait until falling_edge(clk2x); end loop;
      end if;
      for j in 0 to 3 loop
        response(16*j+15 downto 16*j) := pixel(i*4+j);
      end loop;
      supplied <= response;
      valid <= '1';
      wait until falling_edge(clk2x);
      assert rd='0' severity failure;
    end loop;
    valid <= '0';
  end process;

  check : process(clk2x)
  begin
    if rising_edge(clk2x) and reset='0' then
      assert wr='0' and fifo_error/='1' and rect_error/='1' and gpu_error/='1'
        report "Unexpected write or GPU error" severity failure;
    end if;
  end process;

  client : process
    variable stall_count, trial : natural := 0;
    variable waiting : natural;
    procedure send(addr : natural; value : std_logic_vector(31 downto 0)) is
    begin
      wait until falling_edge(clk1x);
      reg_addr <= to_unsigned(addr,4);
      reg_data <= value;
      bus_write <= '1';
      wait until falling_edge(clk1x);
      bus_write <= '0';
    end procedure;
  begin
    wait for 2 us;
    wait until rising_edge(clk1x);
    reset <= '0';
    wait for 1 us;
    send(4,x"00000000");
    wait for 1 us;
    for x in 0 to 3 loop
      for width in 1 to 16 loop
        trial := trial+1;
        stall_count := 0;
        send(0,x"C0000000");
        send(0,x"0004" & std_logic_vector(to_unsigned(x,16)));
        send(0,x"0001" & std_logic_vector(to_unsigned(width,16)));
        wait until rd='1';
        for k in 0 to (width-1)/2 loop
          wait until falling_edge(clk1x);
          reg_addr <= x"0";
          cpu_read <= '1';
          wait until falling_edge(clk1x);
          cpu_read <= '0';
          waiting := 0;
          while stalled='1' loop
            waiting := waiting+1;
            wait until falling_edge(clk1x);
          end loop;
          assert stalled='0' and (k/=0 or waiting>0) severity failure;
          stall_count := stall_count + waiting;
          assert returned(15 downto 0)=pixel(x+2*k)
            report "Wrong first pixel " & to_hstring(returned) severity failure;
          if 2*k+1 < width then
            assert returned(31 downto 16)=pixel(x+2*k+1)
              report "Wrong second pixel " & to_hstring(returned) severity failure;
          end if;
        end loop;
        for delay in 1 to 32 loop wait until rising_edge(clk1x); end loop;
        wait until falling_edge(clk1x);
        reg_addr <= x"4";
        cpu_read <= '1';
        wait until falling_edge(clk1x);
        cpu_read <= '0';
        assert idle='1' and returned(27)='0' and requests=trial severity failure;
        report "READBACK," & integer'image(x) & "," & integer'image(width) & "," &
          integer'image(received) & "," & integer'image(stall_count);
      end loop;
    end loop;
    std.env.finish;
  end process;
end architecture;
