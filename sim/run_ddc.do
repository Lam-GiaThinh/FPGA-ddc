# run_ddc.do
onerror {abort all}
quit -sim

vlib work
vlog -sv ../rtl/nco.sv ../rtl/mixer.sv ../rtl/fir.sv ../rtl/decimator.sv ../rtl/ddc_top.sv ../tb/tb_ddc.sv

vsim -voptargs=+acc -onfinish stop tb_ddc

add wave -radix decimal /tb_ddc/din
add wave -radix decimal -format analog-step -height 100 -min -16000 -max 16000 /tb_ddc/i_out
add wave -radix decimal -format analog-step -height 100 -min -16000 -max 16000 /tb_ddc/q_out
add wave /tb_ddc/out_valid

run -all
wave zoom full