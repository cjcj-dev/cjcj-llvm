; RUN: llc --cangjie-pipeline --cj-safepoint-outline=false -mtriple=x86_64-unknown-linux-gnu -mcpu=skylake -O2 < %s | FileCheck %s --check-prefix=LINUX-AVX2
; RUN: llc --cangjie-pipeline --cj-safepoint-outline=false -mtriple=x86_64-unknown-linux-gnu -mcpu=skylake-avx512 -O2 < %s | FileCheck %s --check-prefix=LINUX-AVX512
; RUN: llc --cangjie-pipeline --cj-safepoint-outline=false -mtriple=x86_64-pc-windows-gnu -mcpu=skylake -O2 < %s | FileCheck %s --check-prefix=WIN64-AVX2

; Verify that gc "cangjie" functions never trigger dynamic stack realignment
; (andq $-32/-64, %rsp) when spilling AVX/AVX2/AVX-512 vector registers across
; calls or safepoints, keeping fixed RBP-relative GC root slots and non-zero
; stackmap StackSize across Linux AVX2, Linux AVX-512, and Windows x64.

declare void @callee(i8 addrspace(1)*)
declare cangjiegccc void @CJ_MCC_HandleSafepoint() "gc-safepoint"
declare token @llvm.experimental.gc.statepoint.p0f_isVoidp1i8f(i64 immarg, i32 immarg, void (i8 addrspace(1)*)*, i32 immarg, i32 immarg, ...)
declare i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token, i32 immarg, i32 immarg)

; LINUX-AVX2-LABEL: test_gcroot_spill_with_vec:
; LINUX-AVX2-NOT:   andq $-32, %rsp
; LINUX-AVX2-NOT:   andq $-64, %rsp
; LINUX-AVX2:       vmovupd %ymm{{[0-9]+}}, -{{[0-9]+}}(%rbp)
; LINUX-AVX2:       vzeroupper
; LINUX-AVX2:       callq callee@PLT
; LINUX-AVX2:       vmovupd -{{[0-9]+}}(%rbp), %ymm{{[0-9]+}}

; LINUX-AVX512-LABEL: test_gcroot_spill_with_vec:
; LINUX-AVX512-NOT:   andq $-32, %rsp
; LINUX-AVX512-NOT:   andq $-64, %rsp
; LINUX-AVX512:       vmovupd %zmm{{[0-9]+}}, -{{[0-9]+}}(%rbp)
; LINUX-AVX512:       vzeroupper
; LINUX-AVX512:       callq callee@PLT
; LINUX-AVX512:       vmovupd -{{[0-9]+}}(%rbp), %zmm{{[0-9]+}}

; WIN64-AVX2-LABEL: test_gcroot_spill_with_vec:
; WIN64-AVX2-NOT:   andq $-32, %rsp
; WIN64-AVX2-NOT:   andq $-64, %rsp
; WIN64-AVX2:       vmovupd %ymm{{[0-9]+}}, {{(-?[0-9]+)?}}(%rbp)
; WIN64-AVX2:       vzeroupper
; WIN64-AVX2:       callq callee
; WIN64-AVX2:       vmovupd {{(-?[0-9]+)?}}(%rbp), %ymm{{[0-9]+}}

define i8 addrspace(1)* @test_gcroot_spill_with_vec(
    i8 addrspace(1)* %o0, i8 addrspace(1)* %o1, i8 addrspace(1)* %o2,
    i8 addrspace(1)* %o3, i8 addrspace(1)* %o4, i8 addrspace(1)* %o5,
    i8 addrspace(1)* %o6, i8 addrspace(1)* %o7,
    double* noalias %dst, double* noalias %src) gc "cangjie" {
entry:
  %p1 = bitcast double* %src to <8 x double>*
  %p2 = bitcast double* %dst to <8 x double>*
  %a = load <8 x double>, <8 x double>* %p1, align 64
  %b = load <8 x double>, <8 x double>* %p2, align 64
  %sum = fadd <8 x double> %a, %b
  %sp1 = call token (i64, i32, void (i8 addrspace(1)*)*, i32, i32, ...) @llvm.experimental.gc.statepoint.p0f_isVoidp1i8f(
      i64 2882400000, i32 0, void (i8 addrspace(1)*)* @callee, i32 1, i32 0, i8 addrspace(1)* %o0, i32 0, i32 0)
      [ "gc-live"(i8 addrspace(1)* %o0, i8 addrspace(1)* %o1, i8 addrspace(1)* %o2, i8 addrspace(1)* %o3,
                  i8 addrspace(1)* %o4, i8 addrspace(1)* %o5, i8 addrspace(1)* %o6, i8 addrspace(1)* %o7) ]
  %r0 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 0, i32 0)
  %r1 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 1, i32 1)
  %r2 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 2, i32 2)
  %r3 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 3, i32 3)
  %r4 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 4, i32 4)
  %r5 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 5, i32 5)
  %r6 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 6, i32 6)
  %r7 = call coldcc i8 addrspace(1)* @llvm.experimental.gc.relocate.p1i8(token %sp1, i32 7, i32 7)
  %res = fmul <8 x double> %sum, %a
  store <8 x double> %res, <8 x double>* %p2, align 64
  call void @callee(i8 addrspace(1)* %r0)
  call void @callee(i8 addrspace(1)* %r1)
  call void @callee(i8 addrspace(1)* %r2)
  call void @callee(i8 addrspace(1)* %r3)
  call void @callee(i8 addrspace(1)* %r4)
  call void @callee(i8 addrspace(1)* %r5)
  call void @callee(i8 addrspace(1)* %r6)
  call void @callee(i8 addrspace(1)* %r7)
  ret i8 addrspace(1)* %r0
}

; Verify cangjiegccc calls clobber upper YMM halves (spilled with vmovupd + vzeroupper).
; LINUX-AVX2-LABEL: test_cangjiegccc_safepoint_ymm:
; LINUX-AVX2-NOT:   andq $-32, %rsp
; LINUX-AVX2:       vmovupd %ymm{{[0-9]+}}, -{{[0-9]+}}(%rbp)
; LINUX-AVX2:       vzeroupper
; LINUX-AVX2:       callq CJ_MCC_HandleSafepoint@PLT
; LINUX-AVX2:       vmovupd -{{[0-9]+}}(%rbp), %ymm{{[0-9]+}}

define void @test_cangjiegccc_safepoint_ymm(double* noalias %dst, double* noalias %src) gc "cangjie" {
entry:
  %p1 = bitcast double* %src to <4 x double>*
  %p2 = bitcast double* %dst to <4 x double>*
  %a = load <4 x double>, <4 x double>* %p1, align 32
  %b = load <4 x double>, <4 x double>* %p2, align 32
  %sum = fadd <4 x double> %a, %b
  call cangjiegccc void @CJ_MCC_HandleSafepoint()
  %res = fmul <4 x double> %sum, %a
  store <4 x double> %res, <4 x double>* %p2, align 32
  ret void
}

; LINUX-AVX2-LABEL: .Lstack_map.test_gcroot_spill_with_vec:
; LINUX-AVX2-NEXT:  #StackSize: {{[1-9][0-9]*}}
; LINUX-AVX2:       #Idx[0]: BaseOffset: -{{[0-9]+}}, SlotBits:

; LINUX-AVX512-LABEL: .Lstack_map.test_gcroot_spill_with_vec:
; LINUX-AVX512-NEXT:  #StackSize: {{[1-9][0-9]*}}
; LINUX-AVX512:       #Idx[0]: BaseOffset: -{{[0-9]+}}, SlotBits:

; WIN64-AVX2-LABEL: .Lstack_map.test_gcroot_spill_with_vec:
; WIN64-AVX2-NEXT:  #StackSize: {{[1-9][0-9]*}}
