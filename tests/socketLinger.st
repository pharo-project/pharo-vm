"Run with a Pharo 15 image.
 pharo --headless Pharo.image st --quit tests/socketLinger.st"

| test socket |
test := TestCase new.
socket := Socket newTCP.
[
    socket setOption: 'SO_LINGER' value: 5.
    test assert: (socket getOption: 'SO_LINGER') equals: #(0 5).
    socket setOption: 'SO_LINGER' value: 0.
    test assert: (socket getOption: 'SO_LINGER') equals: #(0 0)
] ensure: [ socket closeAndDestroy ].
Stdio stdout nextPutAll: 'PASS: TCP linger on/off'; lf
