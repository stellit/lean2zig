//! Pure Zig 0.17.0 Tier-1 Runtime for Lean 4 (`lean2zig`).
//! Zero C/C++ dependencies; compiles natively for Windows/macOS/Linux/Android/iOS
//! as well as `wasm32-freestanding`.

pub const object = @import("object.zig");
pub const rc = @import("rc.zig");
pub const closure = @import("closure.zig");
pub const nat_int = @import("nat_int.zig");
pub const string = @import("string.zig");
pub const array = @import("array.zig");
pub const scalar = @import("scalar.zig");
pub const thunk_ref = @import("thunk_ref.zig");
pub const io_shim = @import("io_shim.zig");

pub const Obj = object.Obj;

// Lifecycle & synchronization helpers
pub const init = object.initRuntime;
pub const deinit = rc.deinitRuntime;
pub const getAllocator = object.getAllocator;
pub const allocBytes = object.allocBytes;
pub const freeBytes = object.freeBytes;
pub const registerResetCallback = object.registerResetCallback;
pub const enterCall = object.enterCall;
pub const leaveCall = object.leaveCall;
pub const CallGuard = object.CallGuard;
pub const OnceResult = object.OnceResult;
pub const onceIsDone = object.onceIsDone;
pub const onceBegin = object.onceBegin;
pub const onceEnd = object.onceEnd;
pub const setStdoutHook = object.setStdoutHook;
pub const setStderrHook = object.setStderrHook;
pub const setPanicHook = object.setPanicHook;
/// Root-file safety-panic namespace: put `pub const panic = rt.panic;` in the root source file.
/// Required for Debug/ReleaseSafe builds on iOS/tvOS/visionOS/watchOS (Zig 0.17 std bug); identical
/// to Zig's default handler on all other targets. Generated `generated.zig` already re-exports it.
pub const panic = object.panic;
pub const captureStart = object.captureStart;
pub const captureStop = object.captureStop;
pub const capturedStdout = object.capturedStdout;
pub const capturedStderr = object.capturedStderr;

/// Build a Lean `List String` from a slice of byte slices (validated UTF-8, safe for Windows WTF-8 CLI args).
pub fn mkStringList(items: []const []const u8) Obj {
    var list: Obj = object.box(0); // List.nil
    var i: usize = items.len;
    while (i > 0) {
        i -= 1;
        const node = object.allocCtor(1, 2, 0); // List.cons
        object.ctorSet(node, 0, string.mkStringFromBytes(items[i]));
        object.ctorSet(node, 1, list);
        list = node;
    }
    return list;
}

// Core tagged scalars & object access
pub const isScalar = object.isScalar;
pub const isScalarU8 = object.isScalarU8;
pub const box = object.box;
pub const unbox = object.unbox;
pub const objTag = object.objTag;
pub const ptrTag = object.ptrTag;
pub const allocCtor = object.allocCtor;
pub const ctorGet = object.ctorGet;
pub const ctorSet = object.ctorSet;
pub const ctorSetTag = object.ctorSetTag;
pub const ctorRelease = rc.ctorRelease;
pub const ctorGetUsize = object.ctorGetUsize;
pub const ctorSetUsize = object.ctorSetUsize;
pub const ctorGetUint8 = object.ctorGetUint8;
pub const ctorSetUint8 = object.ctorSetUint8;
pub const ctorGetUint16 = object.ctorGetUint16;
pub const ctorSetUint16 = object.ctorSetUint16;
pub const ctorGetUint32 = object.ctorGetUint32;
pub const ctorSetUint32 = object.ctorSetUint32;
pub const ctorGetUint64 = object.ctorGetUint64;
pub const ctorSetUint64 = object.ctorSetUint64;
pub const ctorGetFloat = object.ctorGetFloat;
pub const ctorSetFloat = object.ctorSetFloat;
pub const ctorGetFloat32 = object.ctorGetFloat32;
pub const ctorSetFloat32 = object.ctorSetFloat32;
pub const boxUint32 = object.boxUint32;
pub const unboxUint32 = object.unboxUint32;
pub const boxUint64 = object.boxUint64;
pub const unboxUint64 = object.unboxUint64;
pub const boxUsize = object.boxUsize;
pub const unboxUsize = object.unboxUsize;
pub const boxFloat = object.boxFloat;
pub const unboxFloat = object.unboxFloat;
pub const boxFloat32 = object.boxFloat32;
pub const unboxFloat32 = object.unboxFloat32;

// Perceus RC
pub const isExclusive = rc.isExclusive;
pub const isExclusiveObj = rc.isExclusiveObj;
pub const isShared = rc.isShared;
pub const inc = rc.inc;
pub const incRef = rc.incRef;
pub const incN = rc.incN;
pub const incRefN = rc.incRefN;
pub const dec = rc.dec;
pub const decRef = rc.decRef;
pub const decRefKnown = rc.decRefKnown;
pub const delObject = rc.delObject;
pub const markPersistent = rc.markPersistent;
pub const markMultiThreaded = rc.markMultiThreaded;

// Closures
pub const allocClosure = closure.allocClosure;
pub const closureSet = closure.closureSet;
pub const closureGet = closure.closureGet;
pub const applySlice = closure.applySlice;
pub const applyM = closure.applyM;
pub const apply1 = closure.apply1;
pub const apply2 = closure.apply2;
pub const apply3 = closure.apply3;
pub const apply4 = closure.apply4;
pub const apply5 = closure.apply5;
pub const apply6 = closure.apply6;
pub const apply7 = closure.apply7;
pub const apply8 = closure.apply8;
pub const apply9 = closure.apply9;
pub const apply10 = closure.apply10;
pub const apply11 = closure.apply11;
pub const apply12 = closure.apply12;
pub const apply13 = closure.apply13;
pub const apply14 = closure.apply14;
pub const apply15 = closure.apply15;
pub const apply16 = closure.apply16;

// Panics
pub const panicInternal = object.panicInternal;
pub const panicOom = object.panicOom;
pub const panicUnreachable = object.panicUnreachable;

// Nat & Int
pub const usizeToNat = nat_int.usizeToNat;
pub const unsignedToNat = nat_int.unsignedToNat;
pub const uint64ToNat = nat_int.uint64ToNat;
pub const cstrToNat = nat_int.cstrToNat;
pub const cstrToInt = nat_int.cstrToInt;
pub const natSucc = nat_int.natSucc;
pub const natPred = nat_int.natPred;
pub const natAdd = nat_int.natAdd;
pub const natSub = nat_int.natSub;
pub const natMul = nat_int.natMul;
pub const natDiv = nat_int.natDiv;
pub const natDivExact = nat_int.natDivExact;
pub const natMod = nat_int.natMod;
pub const natPow = nat_int.natPow;
pub const natPowmod = nat_int.natPowmod;
pub const natGcd = nat_int.natGcd;
pub const natLog2 = nat_int.natLog2;
pub const natSizeInBytes = nat_int.natSizeInBytes;
pub const natDecEq = nat_int.natDecEq;
pub const natDecLe = nat_int.natDecLe;
pub const natDecLt = nat_int.natDecLt;
pub const natLand = nat_int.natLand;
pub const natLor = nat_int.natLor;
pub const natLxor = nat_int.natLxor;
pub const natShiftl = nat_int.natShiftl;
pub const natShiftr = nat_int.natShiftr;
pub const natToInt = nat_int.natToInt;
pub const int64ToInt = nat_int.int64ToInt;
pub const intToInt = nat_int.intToInt;
pub const intNeg = nat_int.intNeg;
pub const intNegSuccOfNat = nat_int.intNegSuccOfNat;
pub const intAdd = nat_int.intAdd;
pub const intSub = nat_int.intSub;
pub const intMul = nat_int.intMul;
pub const intDiv = nat_int.intDiv;
pub const intDivExact = nat_int.intDivExact;
pub const intMod = nat_int.intMod;
pub const intEdiv = nat_int.intEdiv;
pub const intEmod = nat_int.intEmod;
pub const intDecEq = nat_int.intDecEq;
pub const intDecLe = nat_int.intDecLe;
pub const intDecLt = nat_int.intDecLt;
pub const intDecNonneg = nat_int.intDecNonneg;
pub const intToNat = nat_int.intToNat;
pub const natAbs = nat_int.natAbs;
pub const natToDecimalAlloc = nat_int.natToDecimalAlloc;

pub const uint8OfNat = nat_int.uint8OfNat;
pub const uint8OfNatMk = nat_int.uint8OfNatMk;
pub const uint16OfNat = nat_int.uint16OfNat;
pub const uint16OfNatMk = nat_int.uint16OfNatMk;
pub const uint32OfNat = nat_int.uint32OfNat;
pub const uint32OfNatMk = nat_int.uint32OfNatMk;
pub const uint64OfNat = nat_int.uint64OfNat;
pub const uint64OfNatMk = nat_int.uint64OfNatMk;
pub const usizeOfNat = nat_int.usizeOfNat;
pub const usizeOfNatMk = nat_int.usizeOfNatMk;
pub const int8OfInt = nat_int.int8OfInt;
pub const int8OfNat = nat_int.int8OfNat;
pub const int16OfInt = nat_int.int16OfInt;
pub const int16OfNat = nat_int.int16OfNat;
pub const int32OfInt = nat_int.int32OfInt;
pub const int32OfNat = nat_int.int32OfNat;
pub const int64OfInt = nat_int.int64OfInt;
pub const int64OfNat = nat_int.int64OfNat;
pub const isizeOfInt = nat_int.isizeOfInt;
pub const isizeOfNat = nat_int.isizeOfNat;

// String
pub const mkString = string.mkString;
pub const mkStringUnchecked = string.mkStringUnchecked;
pub const mkStringFromBytes = string.mkStringFromBytes;
pub const mkStringFromBytesUnchecked = string.mkStringFromBytesUnchecked;
pub const stringBytes = string.stringBytes;
pub const stringLength = string.stringLength;
pub const stringUtf8ByteSize = string.stringUtf8ByteSize;
pub const stringPush = string.stringPush;
pub const stringAppend = string.stringAppend;
pub const stringMk = string.stringMk;
pub const stringData = string.stringData;
pub const stringDecEq = string.stringDecEq;
pub const stringDecLt = string.stringDecLt;
pub const stringCompare = string.stringCompare;
pub const stringMemcmp = string.stringMemcmp;
pub const stringIsValidPos = string.stringIsValidPos;
pub const stringUtf8Get = string.stringUtf8Get;
pub const stringUtf8GetBang = string.stringUtf8GetBang;
pub const stringUtf8GetFast = string.stringUtf8GetFast;
pub const stringUtf8GetOpt = string.stringUtf8GetOpt;
pub const stringGetByteFast = string.stringGetByteFast;
pub const stringUgetByteFast = string.stringUgetByteFast;
pub const stringUtf8Next = string.stringUtf8Next;
pub const stringUtf8NextFast = string.stringUtf8NextFast;
pub const stringUtf8Prev = string.stringUtf8Prev;
pub const stringUtf8AtEnd = string.stringUtf8AtEnd;
pub const stringUtf8Set = string.stringUtf8Set;
pub const stringUtf8Extract = string.stringUtf8Extract;
pub const stringUtf8ExtractFast = string.stringUtf8ExtractFast;
pub const sliceHash = string.sliceHash;
pub const sliceDecLt = string.sliceDecLt;
pub const stringHash = string.stringHash;
pub const stringValidateUtf8 = string.stringValidateUtf8;
pub const stringToUtf8 = string.stringToUtf8;
pub const stringFromUtf8Unchecked = string.stringFromUtf8Unchecked;
pub const stringMarkLinear = string.stringMarkLinear;
pub const stringPropagateMark = string.stringPropagateMark;
pub const stringOfUSize = string.stringOfUSize;

// Array, ByteArray, FloatArray
pub const allocArray = array.allocArray;
pub const arraySizeRaw = array.arraySizeRaw;
pub const arraySz = array.arraySz;
pub const arrayGetSize = array.arrayGetSize;
pub const mkEmptyArray = array.mkEmptyArray;
pub const mkEmptyArrayWithCapacity = array.mkEmptyArrayWithCapacity;
pub const mkArray = array.mkArray;
pub const arrayUget = array.arrayUget;
pub const arrayUgetBorrowed = array.arrayUgetBorrowed;
pub const arrayFget = array.arrayFget;
pub const arrayFgetBorrowed = array.arrayFgetBorrowed;
pub const arrayGet = array.arrayGet;
pub const arrayGetBorrowed = array.arrayGetBorrowed;
pub const arrayGetPanic = array.arrayGetPanic;
pub const arraySetPanic = array.arraySetPanic;
pub const arrayUset = array.arrayUset;
pub const arrayFset = array.arrayFset;
pub const arraySet = array.arraySet;
pub const arrayPush = array.arrayPush;
pub const arrayPop = array.arrayPop;
pub const arrayUswap = array.arrayUswap;
pub const arrayFswap = array.arrayFswap;
pub const arraySwap = array.arraySwap;
pub const arrayMk = array.arrayMk;
pub const arrayData = array.arrayData;
pub const arrayMarkLinear = array.arrayMarkLinear;
pub const arrayPropagateMark = array.arrayPropagateMark;

pub const sarraySize = array.sarraySize;
pub const sarrayDecEq = array.sarrayDecEq;
pub const sarrayMarkLinear = array.sarrayMarkLinear;
pub const sarrayPropagateMark = array.sarrayPropagateMark;
pub const mkEmptyByteArray = array.mkEmptyByteArray;
pub const byteArraySize = array.byteArraySize;
pub const byteArrayUget = array.byteArrayUget;
pub const byteArrayFget = array.byteArrayFget;
pub const byteArrayGet = array.byteArrayGet;
pub const byteArrayPush = array.byteArrayPush;
pub const byteArrayUset = array.byteArrayUset;
pub const byteArrayFset = array.byteArrayFset;
pub const byteArraySet = array.byteArraySet;
pub const byteArrayMk = array.byteArrayMk;
pub const byteArrayData = array.byteArrayData;
pub const byteArrayHash = array.byteArrayHash;
pub const byteArrayCopySlice = array.byteArrayCopySlice;

pub const mkEmptyFloatArray = array.mkEmptyFloatArray;
pub const floatArraySize = array.floatArraySize;
pub const floatArrayUget = array.floatArrayUget;
pub const floatArrayFget = array.floatArrayFget;
pub const floatArrayGet = array.floatArrayGet;
pub const floatArrayPush = array.floatArrayPush;
pub const floatArrayUset = array.floatArrayUset;
pub const floatArrayFset = array.floatArrayFset;
pub const floatArraySet = array.floatArraySet;
pub const floatArrayMk = array.floatArrayMk;
pub const floatArrayData = array.floatArrayData;

// Thunk, ST.Ref, Task, IO results
pub const mkThunk = thunk_ref.mkThunk;
pub const thunkPure = thunk_ref.thunkPure;
pub const thunkGet = thunk_ref.thunkGet;
pub const thunkGetOwn = thunk_ref.thunkGetOwn;
pub const voidMk = thunk_ref.voidMk;
pub const stMkRef = thunk_ref.stMkRef;
pub const stRefGet = thunk_ref.stRefGet;
pub const stRefTake = thunk_ref.stRefTake;
pub const stRefSet = thunk_ref.stRefSet;
pub const stRefPut = thunk_ref.stRefPut;
pub const stRefSwap = thunk_ref.stRefSwap;
pub const stRefPtrEq = thunk_ref.stRefPtrEq;
pub const taskPure = thunk_ref.taskPure;
pub const taskGetOwn = thunk_ref.taskGetOwn;
pub const taskSpawn = thunk_ref.taskSpawn;
pub const taskMap = thunk_ref.taskMap;
pub const taskBind = thunk_ref.taskBind;
pub const ioResultMkOk = thunk_ref.ioResultMkOk;
pub const ioResultMkError = thunk_ref.ioResultMkError;
pub const ioResultIsOk = thunk_ref.ioResultIsOk;
pub const ioResultIsError = thunk_ref.ioResultIsError;
pub const ioResultGetValue = thunk_ref.ioResultGetValue;
pub const ioResultGetError = thunk_ref.ioResultGetError;
pub const ioResultTakeValue = thunk_ref.ioResultTakeValue;

// IO Shim
pub const ioPrimPutStr = io_shim.ioPrimPutStr;
pub const ioPrimHandlePutStr = io_shim.ioPrimHandlePutStr;
pub const ioPrimHandleFlush = io_shim.ioPrimHandleFlush;
pub const ioPrimGetStdout = io_shim.ioPrimGetStdout;
pub const ioPrimGetStderr = io_shim.ioPrimGetStderr;
pub const getStdout = io_shim.getStdout;
pub const getStderr = io_shim.getStderr;
pub const getStdin = io_shim.getStdin;
pub const ioInitializing = io_shim.ioInitializing;
pub const ioMarkEndInitialization = io_shim.ioMarkEndInitialization;
pub const mkIoUserError = io_shim.mkIoUserError;
pub const ioResultShowError = io_shim.ioResultShowError;
pub const systemPlatformWindows = io_shim.systemPlatformWindows;
pub const systemPlatformOsx = io_shim.systemPlatformOsx;
pub const systemPlatformLinux = io_shim.systemPlatformLinux;
pub const systemPlatformEmscripten = io_shim.systemPlatformEmscripten;
pub const systemPlatformTarget = io_shim.systemPlatformTarget;
pub const systemPlatformNbits = io_shim.systemPlatformNbits;
pub const internalGetHardwareConcurrency = io_shim.internalGetHardwareConcurrency;
pub const ioUnsupported = io_shim.ioUnsupported;
