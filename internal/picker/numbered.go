// Package picker lets the user choose one item from a list.
package picker

import (
	"fmt"
	"io"
	"strconv"
	"strings"
)

// ReadLine reads one line a byte at a time: whatever follows it stays unread
// for the next question, or for the tool that runs next. ok is false on end of input.
func ReadLine(r io.Reader) (line string, ok bool) {
	var b []byte
	// Windows PowerShell with a UTF-8 console starts piped input with a byte-order mark.
	defer func() { line = strings.TrimPrefix(line, string(rune(0xfeff))) }()
	one := make([]byte, 1)
	for {
		n, err := r.Read(one)
		if n > 0 {
			if one[0] == '\n' {
				return strings.TrimSuffix(string(b), "\r"), true
			}
			b = append(b, one[0])
		}
		if err != nil {
			return string(b), len(b) > 0
		}
	}
}

// Numbered is the picker that works in any terminal. Enter or anything that is
// not a listed number cancels.
func Numbered(in io.Reader, out io.Writer, title string, items []string) (int, bool) {
	fmt.Fprintln(out, title)
	for i, it := range items {
		fmt.Fprintf(out, "%3d) %s\n", i+1, it)
	}
	fmt.Fprintf(out, "Pick 1-%d (Enter cancels): ", len(items))
	line, ok := ReadLine(in)
	n, err := strconv.Atoi(strings.TrimSpace(line))
	if !ok || err != nil || n < 1 || n > len(items) {
		return 0, false
	}
	return n - 1, true
}
