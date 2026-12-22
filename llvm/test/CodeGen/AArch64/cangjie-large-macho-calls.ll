; RUN: llc -mtriple=arm64-apple-ios -code-model=large -O0 -fast-isel -global-isel=0 %s -o - | FileCheck %s
; RUN: llc -mtriple=arm64-apple-ios -code-model=large -O2 %s -o - | FileCheck %s
; RUN: llc -mtriple=arm64-apple-ios -code-model=large -O0 -fast-isel -global-isel=0 -stop-after=finalize-isel %s -o - | FileCheck %s --check-prefix=ISEL
; RUN: llc -mtriple=arm64-apple-ios -code-model=large -O2 -stop-after=finalize-isel %s -o - | FileCheck %s --check-prefix=ISEL

; FastISel and SelectionDAG must preserve these calls for AsmPrinter to
; supply the native stub and package metadata before calling via the GOT.
@cfn.CJStubGV = internal global ptr @cfn
declare void @CJ_MCC_C2NStub(...)
declare void @cfn() "cj2c"
declare void @CJ_MRT_PreInitializePackage(ptr)

define void @c2n() gc "cangjie" {
; CHECK-LABEL: _c2n:
; CHECK: adrp x9, _cfn.CJStubGV@PAGE
; CHECK: adrp x16, _CJ_MCC_C2NStub@GOTPAGE
; CHECK-NEXT: ldr x16, [x16, _CJ_MCC_C2NStub@GOTPAGEOFF]
; CHECK-NEXT: blr x16
  call void @cfn()
  ret void
}

define void @preinit() gc "cangjie" {
; CHECK-LABEL: _preinit:
; CHECK: adrp x0, __CJMetadataStart@GOTPAGE
; CHECK-NEXT: ldr x0, [x0, __CJMetadataStart@GOTPAGEOFF]
; CHECK-NEXT: ldr x0, [x0]
; CHECK-NEXT: adrp x16, _CJ_MRT_PreInitializePackage@GOTPAGE
; CHECK-NEXT: ldr x16, [x16, _CJ_MRT_PreInitializePackage@GOTPAGEOFF]
; CHECK-NEXT: blr x16
  call void @CJ_MRT_PreInitializePackage(ptr null)
  ret void
}

declare void @CJ_MCC_HandleSafepoint()
declare void @CJ_Safepoint_Stub()
declare void @CJ_MCC_StackCheck()
declare void @CJ_MCC_ThrowException(ptr addrspace(1))
declare i64 @GetCJThreadIdForMutexOpt()
declare void @ordinary()

define void @runtime(ptr addrspace(1) %ex) gc "cangjie" {
; ISEL-LABEL: name: runtime
; ISEL: LOADgot target-flags(aarch64-got) @ordinary
; ISEL: BLR
; ISEL: BL @CJ_MCC_HandleSafepoint,
; ISEL: BL @CJ_Safepoint_Stub,
; ISEL: BL @CJ_MCC_StackCheck,
; ISEL: BL @GetCJThreadIdForMutexOpt,
; ISEL: BL @CJ_MCC_ThrowException,
  call void @ordinary()
  call void @CJ_MCC_HandleSafepoint()
  call void @CJ_Safepoint_Stub()
  call void @CJ_MCC_StackCheck()
  %tid = call i64 @GetCJThreadIdForMutexOpt()
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %ex)
  unreachable
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
