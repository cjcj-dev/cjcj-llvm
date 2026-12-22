; RUN: llc -O2 -verify-machineinstrs -mtriple=aarch64-unknown-linux-gnu < %s | FileCheck %s
; RUN: llc -O2 -verify-machineinstrs -mtriple=aarch64-unknown-linux-gnu -mattr=+pauth < %s | FileCheck %s
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-darwin < %s | FileCheck %s
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-ios < %s | FileCheck %s
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-ios -code-model=large < %s | FileCheck %s
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-darwin -code-model=large < %s | FileCheck %s

; The large code model reaches the runtime through the GOT on Mach-O. Emit
; objects too: the assembly streamer accepts operands the encoder rejects.
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-ios -code-model=large < %s | FileCheck %s --check-prefix=GOT
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-darwin -code-model=large < %s | FileCheck %s --check-prefix=GOT
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64e-apple-darwin -code-model=large < %s | FileCheck %s --check-prefix=GOT
; RUN: llc -O0 -mtriple=arm64-apple-ios -code-model=large -relocation-model=pic -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O2 -mtriple=arm64-apple-ios -code-model=large -relocation-model=pic -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O0 -mtriple=arm64-apple-ios -code-model=large -relocation-model=static -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O2 -mtriple=arm64-apple-ios -code-model=large -relocation-model=static -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O0 -mtriple=arm64-apple-darwin -code-model=large -relocation-model=pic -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O2 -mtriple=arm64-apple-darwin -code-model=large -relocation-model=pic -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O0 -mtriple=arm64-apple-darwin -code-model=large -relocation-model=static -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O2 -mtriple=arm64-apple-darwin -code-model=large -relocation-model=static -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O0 -mtriple=arm64e-apple-darwin -code-model=large -relocation-model=pic -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O2 -mtriple=arm64e-apple-darwin -code-model=large -relocation-model=pic -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O0 -mtriple=arm64e-apple-darwin -code-model=large -relocation-model=static -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: llc -O2 -mtriple=arm64e-apple-darwin -code-model=large -relocation-model=static -filetype=obj < %s | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC

; The stack check overwrites X9 and, through the stack growth stub, LR. It
; always runs in the entry prologue, ahead of the whole body. Small frames
; need no check, so use large ones.

; GOT-LABEL: _split:
; GOT:       adrp x16, _CJ_MCC_StackGrowStub@GOTPAGE
; GOT-NEXT:  ldr x16, [x16, _CJ_MCC_StackGrowStub@GOTPAGEOFF]
; GOT-NEXT:  blr x16

; RELOC:      ARM64_RELOC_GOT_LOAD_PAGEOFF12 _CJ_MCC_StackGrowStub
; RELOC-NEXT: ARM64_RELOC_GOT_LOAD_PAGE21 _CJ_MCC_StackGrowStub

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare i1 @llvm.is.fpclass.f64(double, i32 immarg)
declare ptr @llvm.returnaddress(i32 immarg)

; The check never calls its target, so no code model may materialize it.
define double @split(double %x, ptr %unused) gc "cangjie" {
; CHECK-LABEL: split:
; CHECK-NOT:   CJ_MCC_StackCheck
; CHECK:       CJ_MCC_StackGrowStub
; CHECK-NOT:   CJ_MCC_StackCheck
; CHECK:       fcmp
entry:
  %frame = alloca [9000 x i8]
  store volatile i8 0, ptr %frame
  %token = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %bad = call i1 @llvm.is.fpclass.f64(double %x, i32 543)
  %gt = fcmp ogt double %x, 1.0
  %cond = or i1 %bad, %gt
  %v = select i1 %cond, double 1.0, double %x
  call void asm sideeffect "", "~{x19}"()
  ret double %v
}

; Read the return address from the frame record, not from the clobbered LR.
define void @return_address(ptr %p) gc "cangjie" {
; CHECK-LABEL: return_address:
; CHECK:       stp x29, x30,
; CHECK:       {{b.gt|blr|bl}}
; CHECK:       stack.check.end
; CHECK-NOT:   mov {{x[0-9]+}}, x30
; CHECK:       ldr [[RA:x[0-9]+]], [x29, #8]
; CHECK:       str {{x[0-9]+}}, [x0]
entry:
  %frame = alloca [9000 x i8]
  store volatile i8 0, ptr %frame
  %token = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %ra = call ptr @llvm.returnaddress(i32 0)
  store ptr %ra, ptr %p
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
