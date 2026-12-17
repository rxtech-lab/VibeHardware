let button = Input(pin: 14, pull: .up)
let led = Output(pin: 15)

onChange(button) {
    led.write(!button.value)
}