//go:build windows

package watch

import (
	"path/filepath"
	"sync"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/sys/windows"
)

const notifyDirName = 0x00000002 // FILE_NOTIFY_CHANGE_DIR_NAME: folder create, delete, rename only

// winWatcher uses one recursive ReadDirectoryChangesW per root, so there is no
// per-folder watch limit and Add is a no-op.
type winWatcher struct {
	events  chan string
	handles []windows.Handle
	wg      sync.WaitGroup
}

// New starts a watcher for the given roots.
func New(roots []string, excludes map[string]bool) (Watcher, error) {
	w := &winWatcher{events: make(chan string, 1024)}
	for _, root := range roots {
		h, err := openDir(root)
		if err != nil {
			continue // missing root: the periodic catch-up scan will notice when it appears
		}
		w.handles = append(w.handles, h)
		w.wg.Add(1)
		go w.pump(h, root, roots, excludes)
	}
	go func() { w.wg.Wait(); close(w.events) }()
	return w, nil
}

func openDir(path string) (windows.Handle, error) {
	p, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return 0, err
	}
	return windows.CreateFile(p, windows.FILE_LIST_DIRECTORY,
		windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE,
		nil, windows.OPEN_EXISTING, windows.FILE_FLAG_BACKUP_SEMANTICS, 0)
}

func (w *winWatcher) pump(h windows.Handle, root string, roots []string, excludes map[string]bool) {
	defer w.wg.Done()
	buf := make([]byte, 64*1024)
	for {
		var n uint32
		err := windows.ReadDirectoryChanges(h, &buf[0], uint32(len(buf)), true, notifyDirName, &n, nil, 0)
		if err != nil {
			return // handle closed
		}
		if n == 0 {
			w.events <- Overflow
			continue
		}
		for _, name := range parseNotifications(buf[:n]) {
			if p := filepath.Join(root, name); !Excluded(p, roots, excludes) {
				w.events <- p
			}
		}
	}
}

// parseNotifications decodes a FILE_NOTIFY_INFORMATION chain into relative names.
func parseNotifications(buf []byte) []string {
	var names []string
	for off := uint32(0); ; {
		next := *(*uint32)(unsafe.Pointer(&buf[off]))
		nameLen := *(*uint32)(unsafe.Pointer(&buf[off+8])) / 2
		chars := unsafe.Slice((*uint16)(unsafe.Pointer(&buf[off+12])), nameLen)
		names = append(names, string(utf16.Decode(chars)))
		if next == 0 {
			return names
		}
		off += next
	}
}

func (w *winWatcher) Add(string) error      { return nil }
func (w *winWatcher) Events() <-chan string { return w.events }

func (w *winWatcher) Close() error {
	for _, h := range w.handles {
		windows.CancelIoEx(h, nil)
		windows.CloseHandle(h)
	}
	return nil
}

// LimitHint is unused on Windows (no per-folder limit) but keeps the API uniform.
func LimitHint() string { return "watch limit reached" }
