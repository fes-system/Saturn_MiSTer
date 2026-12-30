# FES: the retuned video clock and fixed 50 MHz Avalon clock have no
# invariant phase. The mode controls are persistent levels. Only bit zero
# receives the asynchronous level. Bit one and both history taps stay timed.
foreach saturn_level {pal_sync dot_sync reset_sync} {
    set saturn_head [get_pins -compatibility_mode -nocase [format {%s|emu|%s[0]|d} $base $saturn_level]]
    if {[get_collection_size $saturn_head] != 1} {
        error "Saturn PLL mode synchronizer changed: $saturn_level"
    }
    set_false_path -to $saturn_head
}
