; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s --check-prefixes=CHECK,SYSV
; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs -mtriple=x86_64-unknown-linux-gnu -code-model=large < %s | FileCheck %s --check-prefixes=CHECK,SYSV
; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs -mtriple=x86_64-apple-darwin < %s | FileCheck %s --check-prefixes=CHECK,SYSV
; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs -mtriple=x86_64-apple-darwin -code-model=large < %s | FileCheck %s --check-prefixes=CHECK,SYSV
; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs -mtriple=x86_64-w64-mingw32 < %s | FileCheck %s
; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs -mtriple=x86_64-w64-mingw32 -code-model=large < %s | FileCheck %s

; Force the stack check even for small frames to test prologue clobbers.

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare i1 @llvm.is.fpclass.f64(double, i32 immarg)
declare void @llvm.va_start.p0(ptr)

; The check never calls its target, so no code model may materialize it.
define double @split(double %x, ptr %unused) gc "cangjie" {
; CHECK-LABEL: split:
; CHECK-NOT:   CJ_MCC_StackCheck
; CHECK:       jbe {{.*}}stack.overflow
; CHECK-NOT:   CJ_MCC_StackCheck
; CHECK:       {{callq _?CJ_MCC_StackGrowStub}}
entry:
  %token = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %bad = call i1 @llvm.is.fpclass.f64(double %x, i32 543)
  %gt = fcmp ogt double %x, 1.0
  %cond = or i1 %bad, %gt
  %v = select i1 %cond, double 1.0, double %x
  call void asm sideeffect "", "~{rbx}"()
  ret double %v
}

; AL is gone by the time the body runs. It is only an upper bound on the number
; of vector registers, so use the maximum instead.
define void @varargs(i32 %n, ...) gc "cangjie" {
; CHECK-LABEL: varargs:
; SYSV:        jbe {{.*}}stack.overflow
; SYSV:        movb $8, %al
; SYSV:        testb %al, %al
; SYSV:        movaps %xmm0,
; SYSV:        movaps %xmm7,
entry:
  %ap = alloca [32 x i8], align 16
  %token = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void @llvm.va_start.p0(ptr %ap)
  call void asm sideeffect "", "r"(ptr %ap)
  ret void
}

; The prologue must not sink past the early exit.
define void @shrink_wrap(i32 %c) nounwind gc "cangjie" {
; CHECK-LABEL: shrink_wrap:
; CHECK:       pushq %rbx
; CHECK:       testl
entry:
  %z = icmp eq i32 %c, 0
  br i1 %z, label %exit, label %body
body:
  call void asm sideeffect "", "~{rbx}"()
  br label %exit
exit:
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
