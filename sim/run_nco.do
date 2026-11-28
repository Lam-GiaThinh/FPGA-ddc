# run_nco.do
onerror {abort all}
quit -sim

vlib work
vlog -sv ../rtl/nco.sv ../tb/tb_nco.sv
vsim -voptargs=+acc -onfinish stop tb_nco

add wave -radix decimal /tb_nco/dut/cos_out
add wave -radix decimal /tb_nco/dut/msin_out
add wave /tb_nco/dut/valid

run -all
wave zoom full