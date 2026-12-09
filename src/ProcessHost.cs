using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Collections.Generic;

namespace Bitworks.FastLlm {
    // No shell, bounded in-memory output, and no PowerShell callbacks on native threads.
    public sealed class ProcessHost : IDisposable {
        public readonly Process Process = new Process();
        private readonly StringBuilder output = new StringBuilder();
        private readonly StringBuilder placementOutput = new StringBuilder();
        private readonly StringBuilder startupOutput = new StringBuilder();
        private readonly StringBuilder selectedDeviceOutput = new StringBuilder();
        private readonly StringBuilder selectedUnknownDeviceOutput = new StringBuilder();
        private readonly StringBuilder deviceInfoOutput = new StringBuilder();
        private readonly StringBuilder usingDeviceOutput = new StringBuilder();
        private readonly object sync = new object();
        private static readonly Regex OffloadLine = new Regex(@"load_tensors:\s+offloaded\s+([0-9]+)/([0-9]+)\s+layers to GPU\s*$", RegexOptions.CultureInvariant);
        private static readonly Regex BufferLine = new Regex(@"load_tensors:\s+(Vulkan[0-9]+|ROCm[0-9]+)\s+model buffer size\s*=\s*([0-9]+(?:\.[0-9]+)?)\s+MiB\s*$", RegexOptions.CultureInvariant);
        // The pinned b10698 loader prints the backend buffer name and a numeric MiB size.
        // Keep CPU evidence separate from the normal all-GPU placement allowlist.
        private static readonly Regex CpuBufferLine = new Regex(@"load_tensors:\s+(CPU|CPU_Mapped)\s+model buffer size\s*=\s*([0-9]{1,32}(?:\.[0-9]{1,32})?)\s+MiB\s*$", RegexOptions.CultureInvariant);
        private static readonly Regex CpuBufferLikeLine = new Regex(@"load_tensors:\s+CPU(?:_Mapped)?\s+model buffer size\b", RegexOptions.CultureInvariant);
        // Exact b10698 INFO formats in llama-kv-cache.cpp and llama-context.cpp.
        // Normalize only device names and numeric/enum values, never paths or text.
        private static readonly Regex KvLine = new Regex(@"llama_[A-Za-z0-9_]+:\s+(Vulkan[0-9]+|ROCm[0-9]+|CPU(?:_[A-Za-z0-9]+)?)\s+KV buffer size\s*=\s*([0-9]+(?:\.[0-9]+)?)\s+MiB\s*$", RegexOptions.CultureInvariant);
        private static readonly Regex ComputeLine = new Regex(@"sched_reserve:\s+(Vulkan[0-9]+|ROCm[0-9]+|CPU(?:_[A-Za-z0-9]+)?)\s+compute buffer size\s*=\s*([0-9]+(?:\.[0-9]+)?)\s+MiB\s*$", RegexOptions.CultureInvariant);
        private static readonly Regex FlashModeLine = new Regex(@"llama_context:\s+flash_attn\s*=\s*(auto|enabled|disabled)\s*$", RegexOptions.CultureInvariant);
        private static readonly Regex FlashResolvedLine = new Regex(@"resolve_fused_ops:\s+Flash Attention (enabled|not supported, set to disabled)\s*$", RegexOptions.CultureInvariant);
        // b10698 src/llama.cpp llama_prepare_model_devices logs the devices selected by
        // this model load. Vulkan's device_id is a full BDF when VK_EXT_pci_bus_info
        // is available. Retain only the backend name and BDF, never the description.
        private static readonly Regex SelectedDeviceLine = new Regex(@"llama_prepare_model_devices:\s+using device\s+(Vulkan[0-9]{1,2}|ROCm[0-9]{1,2})\s+\(.{1,512}\)\s+\(([0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7])\)\s+-\s+[0-9]{1,12}\s+MiB free\s*$", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
        private static readonly Regex SelectedDeviceUnknownIdLine = new Regex(@"llama_prepare_model_devices:\s+using device\s+(Vulkan[0-9]{1,2}|ROCm[0-9]{1,2})\s+\(.{1,512}\)\s+\(unknown id\)\s+-\s+[0-9]{1,12}\s+MiB free\s*$", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
        // Server device list capture (the device-binding enforce input). Exactly two line shapes are retained, nothing else:
        //   the level-4 device_info entries   "  - <name>: <desc> (<total> MiB, <free> MiB free)"   (common.cpp prints "  - %-8s: %s (%zu MiB, %zu MiB free)")
        //   the llama_prepare_model_devices   "using device <name> (<desc>) (<BDF or unknown id>) - <free> MiB free"   lines
        // b10698 common_init() turns on the log prefix and timestamps, so a real line is "<M.SS.mmm.uuu> <L> " (level letter I/W/E/D) followed by the
        // message, and a COM_TRC device_info entry also carries the "cmn  %12.*s: " tag. Exactly an optional timestamp, an optional single capital
        // level letter and (device_info only) an optional 12-character cmn tag are tolerated before either shape. The description is limited to printable ASCII,
        // a line longer than 256 characters is never retained, and at most 16 entries of each shape are kept. This capture is separate from
        // the selected-device capture above, which is unchanged.
        private static readonly Regex DeviceInfoEntryLine = new Regex(@"^(?:[0-9]{1,6}\.[0-9]{2}\.[0-9]{3}\.[0-9]{3} )?(?:[A-Z] )?(?:cmn  [A-Za-z0-9_ ]{12}: )?  - ([A-Za-z0-9_]{1,16}) *: ([\x20-\x7e]{1,128}) \(([0-9]{1,12}) MiB, ([0-9]{1,12}) MiB free\)[ \t\r]*$", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
        private static readonly Regex UsingDeviceEntryLine = new Regex(@"^(?:[0-9]{1,6}\.[0-9]{2}\.[0-9]{3}\.[0-9]{3} )?(?:[A-Z] )?llama_prepare_model_devices: using device ([A-Za-z0-9_]{1,16}) \(([\x20-\x7e]{1,128})\) \((unknown id|[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7])\) - ([0-9]{1,12}) MiB free[ \t\r]*$", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
        private const int DeviceListMaxEntries = 16;
        private const int DeviceListMaxLineLength = 256;
        private int deviceInfoLike, deviceInfoCaptured, deviceInfoMalformed, deviceInfoDropped;
        private int usingDeviceLike, usingDeviceCaptured, usingDeviceMalformed, usingDeviceDropped;
        private bool deviceListFrozen;
        private int placementLines, placementDropped, tensorLines, offloadLikeLines, bufferLikeLines, cpuBufferLikeLines;
        private int startupLines, startupDropped;
        private int selectedDeviceLikeLines, selectedDeviceLines, selectedDeviceDropped, selectedDeviceMalformed, selectedDeviceUnknownId, selectedDeviceBadFormat;
        private int selectedUnknownDeviceLines, selectedUnknownDeviceDropped;
        private bool startupFrozen;
        private bool selectedDeviceFrozen;
        private bool outputTruncated;
        private bool stdoutCompleted, stderrCompleted;
        private bool discard;
        // The run's API key, when the caller says the child was given one. Kept only to drop any output line that holds it.
        private string secret;
        private int secretLinesDropped;
        private IntPtr job;
        // Called before Start by the one caller that gives its child a key (the supervised server start). Start itself never looks at
        // the start information's environment: reading it would replace a child's inherited environment with a copy, for every caller.
        public void DropLinesContaining(string value) { lock (sync) { secret = String.IsNullOrEmpty(value) ? null : value; } }
        public void Start(ProcessStartInfo info) {
            info.UseShellExecute = false;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            info.CreateNoWindow = true;
            Process.StartInfo = info;
            Process.OutputDataReceived += CaptureOutput;
            Process.ErrorDataReceived += CaptureError;
            if (!Process.Start()) throw new InvalidOperationException("Child process did not start.");
            try {
                if (Environment.OSVersion.Platform == PlatformID.Win32NT) {
                    job = CreateJobObject(IntPtr.Zero, null);
                    if (job == IntPtr.Zero) throw new InvalidOperationException("Cannot create process job.");
                    JobLimits limits = new JobLimits();
                    limits.Basic.LimitFlags = 0x2000; // KILL_ON_JOB_CLOSE
                    if (!SetInformationJobObject(job, 9, ref limits, (uint)Marshal.SizeOf(typeof(JobLimits))) ||
                        !AssignProcessToJobObject(job, Process.Handle))
                        throw new InvalidOperationException("Cannot contain child process in a Windows job.");
                }
                Process.BeginOutputReadLine();
                Process.BeginErrorReadLine();
            } catch { Dispose(); throw; }
        }
        private void CaptureOutput(object sender, DataReceivedEventArgs args) {
            if (args.Data == null) { lock (sync) { stdoutCompleted = true; } return; }
            Capture(sender, args);
        }
        private void CaptureError(object sender, DataReceivedEventArgs args) {
            if (args.Data == null) { lock (sync) { stderrCompleted = true; } return; }
            Capture(sender, args);
        }
        // llama-server prints "api_keys: ****" and the last characters of the key when one is set. Any line with an api_key label, and any
        // line that holds the key itself, is dropped here, before every capture below: it never reaches the output snapshot, the startup,
        // placement or device captures, or anything printed from them. Only the count of dropped lines is kept.
        public static bool IsSecretLine(string line, string secret) {
            if (line == null) return false;
            if (line.IndexOf("api_key", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            return !String.IsNullOrEmpty(secret) && line.IndexOf(secret, StringComparison.Ordinal) >= 0;
        }
        public int SecretLinesDropped { get { lock (sync) { return secretLinesDropped; } } }
        private void Capture(object sender, DataReceivedEventArgs args) {
            lock (sync) {
                if (IsSecretLine(args.Data, secret)) { secretLinesDropped++; return; }
                if (discard) return;
                string line = args.Data.Length > 8192 ? args.Data.Substring(0, 8192) : args.Data;
                if (args.Data.IndexOf("load_tensors:", StringComparison.Ordinal) >= 0) {
                    tensorLines++;
                    if (args.Data.IndexOf("offloaded", StringComparison.Ordinal) >= 0) offloadLikeLines++;
                    if (args.Data.IndexOf("model buffer size", StringComparison.Ordinal) >= 0) bufferLikeLines++;
                    if (CpuBufferLikeLine.IsMatch(line)) cpuBufferLikeLines++;
                }
                Match offload = OffloadLine.Match(line);
                Match buffer = BufferLine.Match(line);
                Match cpuBuffer = CpuBufferLine.Match(line);
                if (!selectedDeviceFrozen && args.Data.IndexOf("llama_prepare_model_devices:", StringComparison.Ordinal) >= 0 &&
                    args.Data.IndexOf("using device", StringComparison.Ordinal) >= 0) {
                    selectedDeviceLikeLines++;
                    try {
                        Match selected = args.Data.Length <= 8192 ? SelectedDeviceLine.Match(line) : null;
                        if (selected == null || !selected.Success) {
                            Match unknown = args.Data.Length <= 8192 ? SelectedDeviceUnknownIdLine.Match(line) : null;
                            bool unknownId = unknown != null && unknown.Success;
                            if (unknownId) {
                                // A well-formed line whose id the engine reported as unknown is counted on its own, not as malformed.
                                selectedDeviceUnknownId++;
                                if (selectedUnknownDeviceLines < 16) {
                                    selectedUnknownDeviceOutput.Append("selected-device-unknown ").AppendLine(unknown.Groups[1].Value);
                                    selectedUnknownDeviceLines++;
                                } else selectedUnknownDeviceDropped++;
                            }
                            else { selectedDeviceMalformed++; selectedDeviceBadFormat++; }
                        }
                        else if (selectedDeviceLines < 16) {
                            selectedDeviceOutput.Append("selected-device ").Append(selected.Groups[1].Value).Append(' ')
                                .AppendLine(selected.Groups[2].Value.ToLowerInvariant());
                            selectedDeviceLines++;
                        } else selectedDeviceDropped++;
                    } catch (RegexMatchTimeoutException) { selectedDeviceMalformed++; selectedDeviceBadFormat++; }
                }
                if (!deviceListFrozen) CaptureDeviceList(args.Data);
                if (offload.Success || buffer.Success || cpuBuffer.Success) {
                    if (placementLines < 64) {
                        if (offload.Success)
                            placementOutput.Append("load_tensors: offloaded ").Append(offload.Groups[1].Value).Append('/').Append(offload.Groups[2].Value).AppendLine(" layers to GPU");
                        else if (buffer.Success)
                            placementOutput.Append("load_tensors: ").Append(buffer.Groups[1].Value).Append(" model buffer size = ").Append(buffer.Groups[2].Value).AppendLine(" MiB");
                        else
                            placementOutput.Append("load_tensors: ").Append(cpuBuffer.Groups[1].Value).Append(" model buffer size = ").Append(cpuBuffer.Groups[2].Value).AppendLine(" MiB");
                        placementLines++;
                    } else placementDropped++;
                }
                if (!startupFrozen) {
                    Match kv = KvLine.Match(line), compute = ComputeLine.Match(line);
                    Match flashMode = FlashModeLine.Match(line), flashResolved = FlashResolvedLine.Match(line);
                    string normalized = null;
                    if (kv.Success) normalized = "kv " + kv.Groups[1].Value + " " + kv.Groups[2].Value;
                    else if (compute.Success) normalized = "compute " + compute.Groups[1].Value + " " + compute.Groups[2].Value;
                    else if (flashMode.Success) normalized = "flash-mode " + flashMode.Groups[1].Value;
                    else if (flashResolved.Success) normalized = "flash-resolved " + (flashResolved.Groups[1].Value == "enabled" ? "enabled" : "disabled");
                    if (normalized != null) {
                        if (startupLines < 32 && startupOutput.Length + normalized.Length + 1 <= 4096) {
                            startupOutput.AppendLine(normalized);
                            startupLines++;
                        } else startupDropped++;
                    }
                }
                output.AppendLine(line);
                if (output.Length > 262144) { output.Remove(0, output.Length - 262144); outputTruncated = true; }
            }
        }
        // Called under the sync lock. The strict patterns run only on lines of at most 256 characters.
        private void CaptureDeviceList(string data) {
            bool usingLike = data.IndexOf("llama_prepare_model_devices:", StringComparison.Ordinal) >= 0 &&
                             data.IndexOf("using device", StringComparison.Ordinal) >= 0;
            bool infoLike = !usingLike && data.IndexOf(" MiB free)", StringComparison.Ordinal) >= 0 &&
                            data.IndexOf("  - ", StringComparison.Ordinal) >= 0;
            if (!usingLike && !infoLike) return;
            bool withinLength = data.Length <= DeviceListMaxLineLength;
            try {
                if (usingLike) {
                    usingDeviceLike++;
                    Match m = withinLength ? UsingDeviceEntryLine.Match(data) : null;
                    if (m == null || !m.Success) { usingDeviceMalformed++; return; }
                    if (usingDeviceCaptured < DeviceListMaxEntries) {
                        string id = m.Groups[3].Value == "unknown id" ? "unknown" : m.Groups[3].Value.ToLowerInvariant();
                        usingDeviceOutput.Append("using-device ").Append(m.Groups[1].Value).Append(' ').Append(id).Append(' ')
                            .Append(m.Groups[4].Value).Append(' ').AppendLine(m.Groups[2].Value);
                        usingDeviceCaptured++;
                    } else usingDeviceDropped++;
                } else {
                    deviceInfoLike++;
                    Match m = withinLength ? DeviceInfoEntryLine.Match(data) : null;
                    if (m == null || !m.Success) { deviceInfoMalformed++; return; }
                    if (deviceInfoCaptured < DeviceListMaxEntries) {
                        deviceInfoOutput.Append("device-info ").Append(m.Groups[1].Value).Append(' ').Append(m.Groups[3].Value).Append(' ')
                            .Append(m.Groups[4].Value).Append(' ').AppendLine(m.Groups[2].Value);
                        deviceInfoCaptured++;
                    } else deviceInfoDropped++;
                }
            } catch (RegexMatchTimeoutException) { if (usingLike) usingDeviceMalformed++; else deviceInfoMalformed++; }
        }
        public string FreezeDeviceInfoEntries() { lock (sync) { deviceListFrozen = true; return deviceInfoOutput.ToString(); } }
        public string FreezeUsingDeviceEntries() { lock (sync) { deviceListFrozen = true; return usingDeviceOutput.ToString(); } }
        public int DeviceInfoLikeLines { get { lock (sync) { return deviceInfoLike; } } }
        public int DeviceInfoMalformedLines { get { lock (sync) { return deviceInfoMalformed; } } }
        public int UsingDeviceLikeLines { get { lock (sync) { return usingDeviceLike; } } }
        public int UsingDeviceMalformedLines { get { lock (sync) { return usingDeviceMalformed; } } }
        public bool DeviceInfoOverflow { get { lock (sync) { return deviceInfoDropped != 0; } } }
        public bool UsingDeviceOverflow { get { lock (sync) { return usingDeviceDropped != 0; } } }
        public string DeviceListCaptureDiagnostics() {
            lock (sync) {
                return String.Format(System.Globalization.CultureInfo.InvariantCulture,
                    "deviceInfo(like={0}, captured={1}, malformed={2}, dropped={3}), usingDevice(like={4}, captured={5}, malformed={6}, dropped={7})",
                    deviceInfoLike, deviceInfoCaptured, deviceInfoMalformed, deviceInfoDropped,
                    usingDeviceLike, usingDeviceCaptured, usingDeviceMalformed, usingDeviceDropped);
            }
        }
        public string Snapshot() { lock (sync) { return output.ToString(); } }
        public bool OutputCompleted { get { lock (sync) { return stdoutCompleted && stderrCompleted; } } }
        public bool OutputTruncated { get { lock (sync) { return outputTruncated; } } }
        public string PlacementSnapshot() { lock (sync) { return placementOutput.ToString(); } }
        public string FreezeStartupDiagnostics() { lock (sync) { startupFrozen = true; return startupOutput.ToString(); } }
        public string FreezeSelectedDeviceIdentity() { lock (sync) { selectedDeviceFrozen = true; return selectedDeviceOutput.ToString(); } }
        public string FreezeSelectedUnknownDeviceIdentity() { lock (sync) { selectedDeviceFrozen = true; return selectedUnknownDeviceOutput.ToString(); } }
        public int SelectedDeviceLikeLines { get { lock (sync) { return selectedDeviceLikeLines; } } }
        public int SelectedDeviceMalformedLines { get { lock (sync) { return selectedDeviceMalformed; } } }
        public int SelectedDeviceUnknownIdLines { get { lock (sync) { return selectedDeviceUnknownId; } } }
        public int SelectedDeviceBadFormatLines { get { lock (sync) { return selectedDeviceBadFormat; } } }
        public bool SelectedDeviceIdentityOverflow { get { lock (sync) { return selectedDeviceDropped != 0; } } }
        public bool SelectedUnknownDeviceIdentityOverflow { get { lock (sync) { return selectedUnknownDeviceDropped != 0; } } }
        public string SelectedDeviceIdentityDiagnostics() {
            lock (sync) {
                return String.Format(System.Globalization.CultureInfo.InvariantCulture,
                    "like={0}, captured={1}, malformed={2}, unknownId={3}, badFormat={4}, dropped={5}",
                    selectedDeviceLikeLines, selectedDeviceLines, selectedDeviceMalformed,
                    selectedDeviceUnknownId, selectedDeviceBadFormat, selectedDeviceDropped);
            }
        }
        public bool StartupDiagnosticsOverflow { get { lock (sync) { return startupDropped != 0; } } }
        public bool PlacementOverflow { get { lock (sync) { return placementDropped != 0; } } }
        public int CpuBufferLikeLines { get { lock (sync) { return cpuBufferLikeLines; } } }
        public string PlacementDiagnostics() {
            lock (sync) {
                return String.Format(System.Globalization.CultureInfo.InvariantCulture,
                    "tensorLines={0}, offloadLike={1}, bufferLike={2}, captured={3}, dropped={4}, generalOutputTruncated={5}",
                    tensorLines, offloadLikeLines, bufferLikeLines, placementLines, placementDropped, outputTruncated);
            }
        }
        public void DiscardOutput() { lock (sync) { discard = true; output.Clear(); } }
        public void Dispose() {
            if (job != IntPtr.Zero) { CloseHandle(job); job = IntPtr.Zero; }
            try {
                if (!Process.HasExited) {
                    var killTree = typeof(Process).GetMethod("Kill", new Type[] { typeof(bool) });
                    if (killTree != null) killTree.Invoke(Process, new object[] { true });
                    else Process.Kill();
                    Process.WaitForExit(5000);
                }
            } catch (InvalidOperationException) { }
            catch (System.ComponentModel.Win32Exception) { } // child already terminating: access denied on Kill/HasExited
            finally { Process.Dispose(); }
        }
        [StructLayout(LayoutKind.Sequential)] private struct BasicLimits {
            public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
            public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass, SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)] private struct IoCounters {
            public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount;
            public ulong ReadTransferCount, WriteTransferCount, OtherTransferCount;
        }
        [StructLayout(LayoutKind.Sequential)] private struct JobLimits {
            public BasicLimits Basic;
            public IoCounters Io;
            public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll")] private static extern bool SetInformationJobObject(IntPtr job, int type, ref JobLimits info, uint length);
        [DllImport("kernel32.dll")] private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
    }

    public sealed class HttpResult {
        public string Body;
        public int Status;
        public double ElapsedMs;
        public string[] Events;
        public double[] EventTimesMs;
    }
    public sealed class GatewayHttpResult {
        public HttpResult Response;
        public string Worker;
        public double? QueueMs;
    }
    public sealed class GatewayMetadataException : IOException {
        public GatewayMetadataException() : base("Gateway response metadata is missing or invalid.") { }
    }
    public static class LoopbackHttp {
        public static HttpResult Request(string url, string body, int timeoutMs, int maxBytes) {
            string worker; double queueMs;
            return RequestCore(url, body, timeoutMs, maxBytes, false, null, out worker, out queueMs);
        }
        // The bearer value is sent only as an Authorization header, only after the loopback check, and is never echoed in an error.
        public static HttpResult Request(string url, string body, int timeoutMs, int maxBytes, string bearer) {
            string worker; double queueMs;
            return RequestCore(url, body, timeoutMs, maxBytes, false, bearer, out worker, out queueMs);
        }
        public static GatewayHttpResult RequestWithGatewayMetadata(string url, string body, int timeoutMs, int maxBytes) {
            string worker; double queueMs;
            HttpResult response = RequestCore(url, body, timeoutMs, maxBytes, true, null, out worker, out queueMs);
            return new GatewayHttpResult { Response=response, Worker=worker,
                QueueMs=Double.IsNaN(queueMs) ? (double?)null : queueMs };
        }
        private static void ReadGatewayMetadata(HttpWebResponse response, out string worker, out double queueMs) {
            string[] workers = response.Headers.GetValues("X-FastLLM-Worker");
            string[] queues = response.Headers.GetValues("X-FastLLM-Queue-Ms");
            if (workers == null || workers.Length != 1 || queues == null || queues.Length != 1 ||
                workers[0] == null || workers[0].Length > 16 || queues[0] == null || queues[0].Length > 16 ||
                (workers[0] != "worker-0" && workers[0] != "worker-1") ||
                !System.Text.RegularExpressions.Regex.IsMatch(queues[0], @"^[0-9]{1,6}(?:\.[0-9]{1,3})?$", System.Text.RegularExpressions.RegexOptions.CultureInvariant) ||
                !Double.TryParse(queues[0], System.Globalization.NumberStyles.AllowDecimalPoint,
                    System.Globalization.CultureInfo.InvariantCulture, out queueMs) ||
                Double.IsNaN(queueMs) || Double.IsInfinity(queueMs) || queueMs < 0 || queueMs > 600000) {
                throw new GatewayMetadataException();
            }
            worker = workers[0];
        }
        private static HttpResult RequestCore(string url, string body, int timeoutMs, int maxBytes,
            bool captureGatewayMetadata, string bearer, out string gatewayWorker, out double gatewayQueueMs) {
            gatewayWorker = null; gatewayQueueMs = Double.NaN;
            Uri uri = new Uri(url);
            if (uri.Scheme != "http" || uri.Host != "127.0.0.1" || !String.IsNullOrEmpty(uri.UserInfo))
                throw new ArgumentException("Only literal IPv4 loopback HTTP is permitted.");
            if (!String.IsNullOrEmpty(bearer)) {
                if (bearer.Length > 256) throw new ArgumentException("The bearer value is not valid.");
                foreach (char c in bearer) if (c < '\u0021' || c > '\u007e') throw new ArgumentException("The bearer value is not valid.");
            }
            var timer = Stopwatch.StartNew();
            // A scoped unnumbered pragma also works with the .NET Framework C# compiler.
#pragma warning disable
            var request = (HttpWebRequest)WebRequest.Create(uri);
#pragma warning restore
            request.Proxy = null;
            request.AllowAutoRedirect = false;
            request.Timeout = timeoutMs;
            request.ReadWriteTimeout = timeoutMs;
            request.KeepAlive = false;
            if (!String.IsNullOrEmpty(bearer)) request.Headers[HttpRequestHeader.Authorization] = "Bearer " + bearer;
            using (var deadline = new System.Threading.Timer(delegate { request.Abort(); }, null, timeoutMs, System.Threading.Timeout.Infinite)) {
            // Windows PowerShell 5.1 can marshal a PowerShell $null argument
            // to an empty C# string. Treat both as a bodyless GET.
            if (!String.IsNullOrEmpty(body)) {
                byte[] bytes = Encoding.UTF8.GetBytes(body);
                request.Method = "POST";
                request.ContentType = "application/json";
                request.ContentLength = bytes.Length;
                using (var stream = request.GetRequestStream()) stream.Write(bytes, 0, bytes.Length);
            }
            HttpWebResponse response;
            // On .NET 5+ (PowerShell 7) the synchronous GetResponse leaks the per-request HttpClient when the
            // request fails (refused or timed out), and the leaked connection attempt can complete later against
            // a single-threaded server, which then waits out a full receive timeout on it. Begin/EndGetResponse
            // always disposes the client. .NET Framework (Windows PowerShell 5.1) keeps GetResponse unchanged,
            // so its Timeout property still applies there. On .NET 5+ the deadline timer's Abort() surfaces as
            // RequestCanceled, which callers that classify timeouts already treat as a timeout.
            bool modernRuntime = Environment.Version.Major >= 5; // .NET Framework 4.x reports 4.0.30319.x
            try {
                response = modernRuntime
                    ? (HttpWebResponse)request.EndGetResponse(request.BeginGetResponse(null, null))
                    : (HttpWebResponse)request.GetResponse();
            }
            catch (WebException error) {
                if (error.Response == null) throw;
                response = (HttpWebResponse)error.Response;
            }
            using (response) {
            // Overload/fail-closed gateway responses need not have a selected worker.
            // Preserve their HTTP status/body; require metadata on successful routing.
            if (captureGatewayMetadata && (int)response.StatusCode >= 200 && (int)response.StatusCode < 300)
                ReadGatewayMetadata(response, out gatewayWorker, out gatewayQueueMs);
            using (var stream = response.GetResponseStream())
            using (var memory = new MemoryStream()) {
                var events = new List<string>();
                var eventTimes = new List<double>();
                var pending = new StringBuilder();
                var decoder = Encoding.UTF8.GetDecoder();
                char[] chars = new char[4096];
                byte[] buffer = new byte[4096];
                while (true) {
                    if (timer.ElapsedMilliseconds > timeoutMs) { request.Abort(); throw new TimeoutException("HTTP deadline exceeded."); }
                    int count = stream.Read(buffer, 0, buffer.Length);
                    if (count == 0) break;
                    if (memory.Length + count > maxBytes) { request.Abort(); throw new InvalidDataException("HTTP response exceeds limit."); }
                    memory.Write(buffer, 0, count);
                    int decoded = decoder.GetChars(buffer, 0, count, chars, 0);
                    for (int i=0; i<decoded; i++) {
                        if (chars[i] == '\n') {
                            string line = pending.ToString().TrimEnd('\r'); pending.Clear();
                            if (line.StartsWith("data: ", StringComparison.Ordinal)) {
                                events.Add(line.Substring(6)); eventTimes.Add(timer.Elapsed.TotalMilliseconds);
                            }
                        } else pending.Append(chars[i]);
                    }
                }
                return new HttpResult { Status = (int)response.StatusCode, Body = Encoding.UTF8.GetString(memory.ToArray()), ElapsedMs = timer.Elapsed.TotalMilliseconds, Events=events.ToArray(), EventTimesMs=eventTimes.ToArray() };
            }
            }
            }
        }
    }
}
