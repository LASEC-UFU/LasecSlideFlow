import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Minimal Windows Job Object binding used to bound and kill the local
/// Python process tree. Limits are enforced by the kernel, not by Python.
class WindowsJobObject {
  WindowsJobObject._(this._handle);

  static final _kernel32 = DynamicLibrary.open('kernel32.dll');

  static final _createJobObject = _kernel32.lookupFunction<
      IntPtr Function(Pointer<Void>, Pointer<Utf16>),
      int Function(Pointer<Void>, Pointer<Utf16>)>('CreateJobObjectW');
  static final _setInformationJobObject = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32),
      int Function(int, int, Pointer<Uint8>, int)>('SetInformationJobObject');
  static final _queryInformationJobObject = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32, Pointer<Uint32>),
      int Function(int, int, Pointer<Uint8>, int,
          Pointer<Uint32>)>('QueryInformationJobObject');
  static final _openProcess = _kernel32.lookupFunction<
      IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)>('OpenProcess');
  static final _assignProcessToJobObject = _kernel32.lookupFunction<
      Int32 Function(IntPtr, IntPtr),
      int Function(int, int)>('AssignProcessToJobObject');
  static final _terminateJobObject = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Uint32), int Function(int, int)>('TerminateJobObject');
  static final _closeHandle = _kernel32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  static const _jobObjectExtendedLimitInformation = 9;
  static const _limitJobTime = 0x00000004;
  static const _limitActiveProcess = 0x00000008;
  static const _limitJobMemory = 0x00000200;
  static const _limitDieOnUnhandledException = 0x00000400;
  static const _limitKillOnJobClose = 0x00002000;
  static const _processSetQuota = 0x0100;
  static const _processTerminate = 0x0001;

  // JOBOBJECT_EXTENDED_LIMIT_INFORMATION on 64-bit Windows.
  static const _structSize = 144;
  static const _offPerJobUserTime = 8;
  static const _offLimitFlags = 16;
  static const _offActiveProcessLimit = 40;
  static const _offJobMemoryLimit = 120;
  static const _offPeakJobMemoryUsed = 136;

  int _handle;

  bool get isOpen => _handle != 0;

  /// Creates a job that kills every member when closed, allows only
  /// [maxProcesses] processes, caps committed memory and total CPU time.
  static WindowsJobObject create({
    required int memoryBytes,
    required Duration cpuTime,
    int maxProcesses = 1,
  }) {
    if (!Platform.isWindows || sizeOf<IntPtr>() != 8) {
      throw UnsupportedError('Job Objects require 64-bit Windows.');
    }
    final handle = _createJobObject(nullptr, nullptr);
    if (handle == 0) throw const OSError('CreateJobObjectW failed');
    final job = WindowsJobObject._(handle);
    final info = calloc<Uint8>(_structSize);
    try {
      final data = info.asTypedList(_structSize).buffer.asByteData(
          info.asTypedList(_structSize).offsetInBytes, _structSize);
      data.setInt64(_offPerJobUserTime, cpuTime.inMicroseconds * 10, Endian.little);
      data.setUint32(
          _offLimitFlags,
          _limitJobTime |
              _limitActiveProcess |
              _limitJobMemory |
              _limitDieOnUnhandledException |
              _limitKillOnJobClose,
          Endian.little);
      data.setUint32(_offActiveProcessLimit, maxProcesses, Endian.little);
      data.setUint64(_offJobMemoryLimit, memoryBytes, Endian.little);
      if (_setInformationJobObject(
              handle, _jobObjectExtendedLimitInformation, info, _structSize) ==
          0) {
        job.close();
        throw const OSError('SetInformationJobObject failed');
      }
    } finally {
      calloc.free(info);
    }
    return job;
  }

  /// Places [pid] in the job. Must happen before the process runs user code.
  void assign(int pid) {
    final process = _openProcess(_processSetQuota | _processTerminate, 0, pid);
    if (process == 0) throw OSError('OpenProcess failed for $pid');
    try {
      if (_assignProcessToJobObject(_handle, process) == 0) {
        throw OSError('AssignProcessToJobObject failed for $pid');
      }
    } finally {
      _closeHandle(process);
    }
  }

  /// Peak committed memory of the whole job, in bytes.
  int? get peakMemoryBytes {
    if (_handle == 0) return null;
    final info = calloc<Uint8>(_structSize);
    try {
      if (_queryInformationJobObject(_handle,
              _jobObjectExtendedLimitInformation, info, _structSize, nullptr) ==
          0) {
        return null;
      }
      final bytes = info.asTypedList(_structSize);
      return ByteData.sublistView(Uint8List.fromList(bytes))
          .getUint64(_offPeakJobMemoryUsed, Endian.little);
    } finally {
      calloc.free(info);
    }
  }

  /// Kills every process in the job (including grandchildren).
  void terminate([int exitCode = 1]) {
    if (_handle != 0) _terminateJobObject(_handle, exitCode);
  }

  /// Closing the last handle kills remaining members (KILL_ON_JOB_CLOSE).
  void close() {
    final handle = _handle;
    _handle = 0;
    if (handle != 0) _closeHandle(handle);
  }
}
