"Run with a Pharo 15 image.
 pharo --headless Pharo.image st --quit tests/socketOptionValues.st
 Compare equivalent requests since kernels can clamp or double buffer sizes.
 The five-character hexadecimal value 0x800 is 2048 in decimal."

| test readSize |
test := TestCase new.
readSize := [ :option |
    | socket result |
    socket := Socket newTCP.
    [
        test assert: (socket setOption: 'SO_RCVBUF' value: option) first equals: 0.
        result := socket getOption: 'SO_RCVBUF'.
        test assert: result first equals: 0.
        result second
    ] ensure: [ socket closeAndDestroy ] ].
test assert: (readSize value: '0x800') equals: (readSize value: 2048).
Stdio stdout nextPutAll: 'PASS: equivalent numeric receive-buffer requests'; lf
