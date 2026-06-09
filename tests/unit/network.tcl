start_server {tags {"network"}} {
    test {NAGLE command requires exactly one argument} {
        catch {r nagle} err
        set _ $err
    } {ERR wrong number of arguments for 'nagle' command}

    test {NAGLE command rejects invalid argument} {
        catch {r nagle invalid} err
        set _ $err
    } {ERR*syntax error: expected 'on' or 'off'*}

    test {NAGLE off disables Nagle} {
        r nagle off
    } {OK}

    test {NAGLE on enables Nagle} {
        r nagle on
    } {OK}

    test {NAGLE off followed by NAGLE on works} {
        r nagle off
        r nagle on
    } {OK}

    test {NAGLE command works with mixed case} {
        r nagle OFF
        r nagle ON
    } {OK}

    test {NAGLE command is accepted after client connects} {
        set result [r ping]
        r nagle off
        set _ $result
    } {PONG}
}
