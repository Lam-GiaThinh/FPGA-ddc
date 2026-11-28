# run_fir.do
onerror {abort all}
quit -sim

vlib work
vlog -sv ../rtl/fir.sv ../tb/tb_fir.sv

vsim -voptargs=+acc -onfinish stop tb_fir

add wave -radix decimal /tb_fir/din
add wave -radix decimal -format analog-step -height 120 -min -32768 -max 32767 /tb_fir/dout
add wave /tb_fir/out_valid

run -all
wave zoom full