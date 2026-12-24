// Compile with .NET Framework csc.exe /platform:x64. No administrative privileges required.
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

internal static class WorkstationJob {
    [StructLayout(LayoutKind.Sequential)]
    struct JobLimits {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWorkingSet, MaxWorkingSet;
        public uint ActiveProcesses;
        public UIntPtr Affinity;
        public uint Priority, Scheduling;
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        public UIntPtr ProcessMemory, JobMemory, PeakProcess, PeakJob;
    }

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr CreateJobObject(IntPtr security, string name);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool SetInformationJobObject(IntPtr job, int info, ref JobLimits limits, uint size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);

    const uint JobTime = 4, ActiveProcess = 8, JobMemory = 0x200, KillOnClose = 0x2000;

    // Windows argv quoting for a direct executable launch without a command interpreter.
    static string Quote(string value) {
        var result = new StringBuilder("\"");
        int n = 0;
        foreach (char c in value) {
            if (c == '\\') { n++; continue; }
            result.Append('\\', c == '"' ? n * 2 + 1 : n).Append(c);
            n = 0;
        }
        return result.Append('\\', n * 2).Append('"').ToString();
    }

    static int Main(string[] args) {
        try {
            int memory = int.Parse(args[0]), seconds = int.Parse(args[1]);
            if (memory < 128 || memory > 2048 || seconds < 1 || seconds > 600) return 125;
            var limits = new JobLimits {
                Flags = JobTime | ActiveProcess | JobMemory | KillOnClose,
                JobTime = TimeSpan.FromSeconds(seconds).Ticks,
                JobMemory = new UIntPtr((ulong)memory * 1024 * 1024),
                ActiveProcesses = 2
            };
            // Join before creating the Node process. The launcher alone owns the non-inheritable
            // job handle. Windows closes it when the launcher exits, including forced termination.
            IntPtr job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero || !SetInformationJobObject(job, 9, ref limits,
                    (uint)Marshal.SizeOf(typeof(JobLimits))) ||
                !AssignProcessToJobObject(job, Process.GetCurrentProcess().Handle)) return 125;

            var command = new StringBuilder();
            for (int i = 4; i < args.Length; i++) command.Append(Quote(args[i])).Append(' ');
            using (var owner = Process.GetProcessById(int.Parse(args[2])))
            using (var child = Process.Start(new ProcessStartInfo(args[3], command.ToString()) {
                UseShellExecute = false, WorkingDirectory = Environment.CurrentDirectory
            })) {
                // Windows may account job time in coarse intervals. Check the running
                // child more often and release the job if the workstation disappears.
                while (!child.WaitForExit(200)) {
                    if (owner.HasExited) return 125;
                    if (child.TotalProcessorTime.TotalSeconds >= seconds) return 126;
                }
                return child.ExitCode;
            }
        } catch { return 125; }
    }
}
