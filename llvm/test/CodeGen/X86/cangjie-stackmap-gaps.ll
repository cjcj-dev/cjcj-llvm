; RUN: llc -cangjie-stack-check-size=0 -O2 -mtriple=x86_64-unknown-linux-gnu -cj-stack-grow=false %s -o - | FileCheck %s --check-prefixes=CHECK
; RUN: llc -cangjie-stack-check-size=0 -O2 -mtriple=x86_64-w64-mingw32 -cj-stack-grow=false %s -o - | FileCheck %s --check-prefixes=CHECK,WIN

; Verify that every Cangjie runtime/stub call lowering on X86 records a
; stackmap row even when no GC roots or debug line info exist, keeps the
; stackmap label before any WinEH post-call NOP or INT3, and never leaves a
; noreturn SOFE call at FunctionEnd.

@cfn.CJStubGV = internal global ptr @cfn
@managed_callee.CJStubGV = internal global ptr @managed_callee

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @CJ_MCC_ThrowException(ptr addrspace(1)) noreturn
declare void @CJ_MRT_PreInitializePackage(ptr)
declare void @CJ_MCC_C2NStub(...)
declare void @CJ_MCC_N2CStub(...)
declare void @cfn() "cj2c"
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64, i64)
declare i32 @__gxx_personality_seh0(...)
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)

; 1. emitSOFECall (-cj-stack-grow=false): recordCJEmptyStackMap + int3.
define void @sofe_test() "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: sofe_test:
; CHECK:       jbe [[SOFE:.Lstack.overflow[0-9]+]]
; CHECK:       [[SOFE]]:
; CHECK:       callq CJ_MCC_ThrowStackOverflowError
; CHECK-NEXT:  [[L_SOFE:.Ltmp[0-9]+]]:
; CHECK-NEXT:  int3
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %tok = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  ret void
}

; 2. emitCJThrowException: plain (non-statepoint) call with no debug info.
define void @throw_plain(ptr addrspace(1) %e) gc "cangjie" {
; CHECK-LABEL: throw_plain:
; CHECK:       callq CJ_MCC_ThrowException
; CHECK-NEXT:  [[L_THROW_PLAIN:.Ltmp[0-9]+]]:
entry:
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %e)
  unreachable
}

; 3. emitCJThrowException: statepoint call with WinEH personality so
; maybeEmitNopAfterCallForWindowsEH emits int3/nop AFTER the stackmap label.
define void @throw_statepoint(ptr addrspace(1) %e) gc "cangjie" personality ptr @__gxx_personality_seh0 {
; CHECK-LABEL: throw_statepoint:
; CHECK:       callq CJ_MCC_ThrowException
; CHECK-NEXT:  [[L_THROW_SP:.Ltmp[0-9]+]]:
; WIN-NEXT:    int3
entry:
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 10, i32 0, ptr elementtype(void (ptr addrspace(1))) @CJ_MCC_ThrowException, i32 1, i32 0, ptr addrspace(1) %e, i32 0, i32 0)
  unreachable
}

; 4. emitMetadataAddress: plain call right before ret (Win64 SEH_BeginEpilogue -> nop).
define void @preinit_plain() gc "cangjie" {
; CHECK-LABEL: preinit_plain:
; CHECK:       callq CJ_MRT_PreInitializePackage
; CHECK-NEXT:  [[L_PREINIT_PLAIN:.Ltmp[0-9]+]]:
; WIN-NEXT:    nop
; WIN-NEXT:    .seh_startepilogue
entry:
  call void @CJ_MRT_PreInitializePackage(ptr null)
  ret void
}

; 5. emitMetadataAddress: statepoint call right before ret.
define void @preinit_statepoint() gc "cangjie" {
; CHECK-LABEL: preinit_statepoint:
; CHECK:       callq CJ_MRT_PreInitializePackage
; CHECK-NEXT:  [[L_PREINIT_SP:.Ltmp[0-9]+]]:
; WIN-NEXT:    nop
; WIN-NEXT:    .seh_startepilogue
entry:
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 11, i32 0, ptr elementtype(void (ptr)) @CJ_MRT_PreInitializePackage, i32 1, i32 0, ptr null, i32 0, i32 0)
  ret void
}

; 6. emitCangjieCallStubInstImpl: non-statepoint non-tail cj2c call before ret.
define void @c2n_plain() gc "cangjie" {
; CHECK-LABEL: c2n_plain:
; CHECK:       callq CJ_MCC_C2NStub
; CHECK-NEXT:  [[L_C2N_PLAIN:.Ltmp[0-9]+]]:
; WIN-NEXT:    nop
; WIN-NEXT:    .seh_startepilogue
entry:
  call void @cfn()
  ret void
}

; 7. emitMccNewObjectFastPath: statepoint before ret (Win64 post-call nop).
define ptr addrspace(1) @newobj_before_epilogue(ptr %ti) gc "cangjie" {
; CHECK-LABEL: newobj_before_epilogue:
; CHECK:       callq CJ_MCC_NewObject
; CHECK-NEXT:  .LNewObjectFinish0:
; CHECK-NEXT:  [[L_NEWOBJ:.Ltmp[0-9]+]]:
; WIN-NEXT:    nop
; WIN-NEXT:    .seh_startepilogue
entry:
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 12, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24, i32 0, i32 0)
  %res = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %tok)
  ret ptr addrspace(1) %res
}

; 8. emitCJNewArrayFastPath: statepoint before ret (Win64 post-call nop).
define ptr addrspace(1) @newarray_before_epilogue(ptr %ti, i64 %len, i64 %sz) gc "cangjie" {
; CHECK-LABEL: newarray_before_epilogue:
; CHECK:       callq CJ_MCC_NewArray
; CHECK-NEXT:  .LNewArrayFin0:
; CHECK-NEXT:  [[L_NEWARRAY:.Ltmp[0-9]+]]:
; WIN-NEXT:    nop
; WIN-NEXT:    .seh_startepilogue
entry:
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 6, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64, i64)) @CJ_MCC_NewArray, i32 3, i32 0, ptr %ti, i64 %len, i64 %sz)
  %res = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %tok)
  ret ptr addrspace(1) %res
}

; 9. Non-GC cjstub wrapper must NOT gain a Cangjie stackmap entry.
define internal void @managed_callee() noinline "c2cj" "cfunc" gc "cangjie" {
  ret void
}

define void @n2c_wrapper() "cfunc" "cjstub" {
; CHECK-LABEL: n2c_wrapper:
; CHECK:       callq CJ_MCC_N2CStub
  call void @managed_callee()
  ret void
}

; Verify emitted stackmap rows reference every label above.
; CHECK-LABEL: .Lstack_map.sofe_test:
; CHECK:       .long [[L_SOFE]]-sofe_test
; CHECK-LABEL: .Lstack_map.throw_plain:
; CHECK:       StackMapItem nums:1
; CHECK:       .long [[L_THROW_PLAIN]]-throw_plain
; CHECK-LABEL: .Lstack_map.throw_statepoint:
; CHECK:       StackMapItem nums:1
; CHECK:       .long [[L_THROW_SP]]-throw_statepoint
; CHECK-LABEL: .Lstack_map.preinit_plain:
; CHECK:       .long [[L_PREINIT_PLAIN]]-preinit_plain
; CHECK-LABEL: .Lstack_map.preinit_statepoint:
; CHECK:       .long [[L_PREINIT_SP]]-preinit_statepoint
; CHECK-LABEL: .Lstack_map.c2n_plain:
; CHECK:       .long [[L_C2N_PLAIN]]-c2n_plain
; CHECK-LABEL: .Lstack_map.newobj_before_epilogue:
; CHECK:       .long [[L_NEWOBJ]]-newobj_before_epilogue
; CHECK-LABEL: .Lstack_map.newarray_before_epilogue:
; CHECK:       .long [[L_NEWARRAY]]-newarray_before_epilogue
; CHECK-NOT:   .Lstack_map.n2c_wrapper:

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
