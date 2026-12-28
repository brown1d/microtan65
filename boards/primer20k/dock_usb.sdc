create_clock -name cpu_reference -period 37.037 [get_ports clk_27mhz]
create_clock -name usb_ulpi -period 16.667 [get_ports usb_clk]
# Constrain the synthesized clock nets as well as the package inputs.
create_clock -name system_internal -period 37.037 [get_nets machine.system.clk]
create_clock -name pixel_internal -period 39.683 [get_nets clock_lane.pixel_clk]
create_clock -name usb_internal -period 16.667 [get_nets usb.keyboard.decoder.clk]
