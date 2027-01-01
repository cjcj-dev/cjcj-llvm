; REQUIRES: x86-registered-target, aarch64-registered-target

; Barrier lowering must emit the explicit llvm.cj.get.thread.gc.data intrinsic
; instead of inline asm with a proxy *m memory operand.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s --check-prefix=IR
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s --check-prefix=IR

; ISel must select CJ_GET_THREAD_GC_DATA with explicit reserved register use
; (R15 on x86-64, X28 on AArch64) at both -O0 and -O2.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -stop-after=finalize-isel -verify-machineinstrs < %s | FileCheck %s --check-prefix=MIR-X64
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O0 -stop-after=finalize-isel -verify-machineinstrs < %s | FileCheck %s --check-prefix=MIR-X64
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -stop-after=finalize-isel -verify-machineinstrs < %s | FileCheck %s --check-prefix=MIR-ARM64
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O0 -stop-after=finalize-isel -verify-machineinstrs < %s | FileCheck %s --check-prefix=MIR-ARM64

; Final assembly must load offset 96 through the TLS register and reload across
; a native transition call rather than hoisting the second read past it.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -verify-machineinstrs < %s | FileCheck %s --check-prefix=ASM-X64
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -verify-machineinstrs < %s | FileCheck %s --check-prefix=ASM-ARM64
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O0 -verify-machineinstrs < %s | FileCheck %s --check-prefix=ASM-ARM64

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @native_transition() "cj2c"
declare void @use(ptr addrspace(1)) "gc-leaf-function"

; IR-LABEL: define void @barrier_across_transition(
; IR-NOT:   call ptr asm
; IR:       call ptr @llvm.cj.get.thread.gc.data()
; IR:       call void @native_transition()
; IR:       call ptr @llvm.cj.get.thread.gc.data()

; MIR-X64-LABEL: name: barrier_across_transition
; MIR-X64-NOT:   INLINEASM
; MIR-X64:       CJ_GET_THREAD_GC_DATA implicit $r15
; MIR-X64:       CALL64pcrel32 {{.*}}@native_transition
; MIR-X64:       CJ_GET_THREAD_GC_DATA implicit $r15

; MIR-ARM64-LABEL: name: barrier_across_transition
; MIR-ARM64-NOT:   INLINEASM
; MIR-ARM64:       CJ_GET_THREAD_GC_DATA implicit $x28
; MIR-ARM64:       BL @native_transition
; MIR-ARM64:       CJ_GET_THREAD_GC_DATA implicit $x28

; ASM-X64-LABEL: barrier_across_transition:
; ASM-X64:       movq 96(%r15), %
; ASM-X64:       callq native_transition
; ASM-X64:       movq 96(%r15), %

; ASM-ARM64-LABEL: barrier_across_transition:
; ASM-ARM64:       ldr x{{[0-9]+}}, [x28, #96]
; ASM-ARM64:       bl native_transition
; ASM-ARM64:       ldr x{{[0-9]+}}, [x28, #96]

define void @barrier_across_transition(ptr addrspace(1) %o) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  call void @native_transition()
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

!0 = !{}
