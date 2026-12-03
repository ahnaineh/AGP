using System;
using System.Runtime.InteropServices;
using System.Threading;

// Stands in for a running AGP in the Windows release smoke test. Each case
// holds AGP's single-instance mutex on its own thread.
public static class FakeAgp {
  const string MutexName = @"Local\AGPMeetingNotebook.SingleInstance";

  delegate IntPtr WndProc(IntPtr hwnd, uint message, IntPtr wparam, IntPtr lparam);

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct WndClass {
    public uint style;
    public WndProc proc;
    public int classExtra;
    public int windowExtra;
    public IntPtr instance;
    public IntPtr icon;
    public IntPtr cursor;
    public IntPtr background;
    public string menuName;
    public string className;
  }

  [StructLayout(LayoutKind.Sequential)]
  struct Msg {
    public IntPtr hwnd;
    public uint message;
    public IntPtr wparam;
    public IntPtr lparam;
    public uint time;
    public int x;
    public int y;
  }

  [StructLayout(LayoutKind.Sequential)]
  struct SecurityAttributes {
    public int length;
    public IntPtr descriptor;
    public bool inherit;
  }

  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern ushort RegisterClassW(ref WndClass windowClass);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern IntPtr CreateWindowExW(uint exStyle, string className, string title, uint style,
      int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
  [DllImport("user32.dll")]
  static extern IntPtr DefWindowProcW(IntPtr hwnd, uint message, IntPtr wparam, IntPtr lparam);
  [DllImport("user32.dll")]
  static extern bool DestroyWindow(IntPtr hwnd);
  [DllImport("user32.dll")]
  static extern int GetMessageW(out Msg message, IntPtr hwnd, uint min, uint max);
  [DllImport("user32.dll")]
  static extern IntPtr DispatchMessageW(ref Msg message);
  [DllImport("user32.dll")]
  static extern void PostQuitMessage(int code);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern uint RegisterWindowMessageW(string name);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
  static extern IntPtr GetModuleHandleW(string name);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern IntPtr CreateMutexW(ref SecurityAttributes attributes, bool owned, string name);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern IntPtr CreateMutexW(IntPtr attributes, bool owned, string name);
  [DllImport("kernel32.dll")]
  static extern bool ReleaseMutex(IntPtr mutex);
  [DllImport("kernel32.dll")]
  static extern bool CloseHandle(IntPtr handle);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(
      string sddl, uint revision, out IntPtr descriptor, IntPtr size);

  static WndProc proc;

  // A closing AGP: a hidden window that, when a second launch signals it,
  // closes without showing itself and then releases the mutex.
  public static void StartClosing() {
    Start(ready => {
      IntPtr mutex = CreateMutexW(IntPtr.Zero, true, MutexName);
      uint show = RegisterWindowMessageW("AGPMeetingNotebook.ShowWindow");
      proc = (hwnd, message, wparam, lparam) => {
        if (message == show) {
          DestroyWindow(hwnd);
          return IntPtr.Zero;
        }
        if (message == 0x0002) {  // WM_DESTROY
          PostQuitMessage(0);
          return IntPtr.Zero;
        }
        return DefWindowProcW(hwnd, message, wparam, lparam);
      };
      var windowClass = new WndClass {
        proc = proc,
        instance = GetModuleHandleW(null),
        className = "FLUTTER_RUNNER_WIN32_WINDOW",
      };
      RegisterClassW(ref windowClass);
      CreateWindowExW(0, windowClass.className, "AGP Meeting notebook", 0, 0, 0, 100, 100,
          IntPtr.Zero, IntPtr.Zero, windowClass.instance, IntPtr.Zero);
      ready.Set();
      Msg msg;
      while (GetMessageW(out msg, IntPtr.Zero, 0, 0) > 0) DispatchMessageW(ref msg);
      ReleaseMutex(mutex);
      CloseHandle(mutex);
    });
  }

  // An elevated AGP: a mutex this user cannot open (empty DACL) and no
  // window. It exits after |milliseconds|.
  public static void StartDenied(int milliseconds) {
    Start(ready => {
      IntPtr descriptor;
      if (!ConvertStringSecurityDescriptorToSecurityDescriptorW("D:", 1, out descriptor, IntPtr.Zero)) {
        throw new InvalidOperationException("Could not build the security descriptor.");
      }
      var attributes = new SecurityAttributes {
        length = Marshal.SizeOf(typeof(SecurityAttributes)),
        descriptor = descriptor,
      };
      IntPtr mutex = CreateMutexW(ref attributes, true, MutexName);
      ready.Set();
      Thread.Sleep(milliseconds);
      ReleaseMutex(mutex);
      CloseHandle(mutex);
    });
  }

  static void Start(Action<ManualResetEvent> run) {
    var ready = new ManualResetEvent(false);
    var thread = new Thread(() => run(ready)) { IsBackground = true };
    thread.Start();
    if (!ready.WaitOne(10000)) throw new TimeoutException("The stand-in AGP did not start.");
  }
}
