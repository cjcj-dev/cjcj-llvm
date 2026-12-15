; RUN: llc -mtriple=aarch64-linux-gnu -cangjie-pipeline -stop-after=localstackalloc < %s | FileCheck %s --check-prefix=MIR
; RUN: llc -mtriple=aarch64-linux-gnu -cangjie-pipeline < %s | FileCheck %s --check-prefix=ASM
;
; Verify LocalStackSlotAllocation under Cangjie GC:
; 1. Pure non-pointer allocas at large SP-relative offsets share a materialized
;    FrameBaseReg (ADDXri %stack.0.x / %stack.1.y) rather than keeping raw
;    %stack.0 / %stack.1 operands on STRBBui.
; 2. GC-pointer-bearing allocas at the same large offsets skip FrameBaseReg
;    indirection and keep direct %stack.0 / %stack.1 references on STRBBui.

declare void @sink(i8*)

; MIR-LABEL: name: large_non_ptr_frame
; MIR: %[[BASE:[0-9]+]]:gpr64sp = ADDXri %stack.{{[01]}}
; MIR: STRBBui %{{[0-9]+}}, %[[BASE]],
; MIR: STRBBui %{{[0-9]+}}, %[[BASE]],
; ASM-LABEL: large_non_ptr_frame:
; ASM: ret
define void @large_non_ptr_frame(i8 %a, i8 %b) gc "cangjie" {
entry:
  %x = alloca i8, align 1
  %y = alloca i8, align 1
  %pad = alloca [5000 x i8], align 8
  %p0 = getelementptr inbounds [5000 x i8], [5000 x i8]* %pad, i64 0, i64 0
  call void @sink(i8* %p0)
  store volatile i8 %a, i8* %x, align 1
  store volatile i8 %b, i8* %y, align 1
  ret void
}

%GCRec = type { i8, i8 addrspace(1)* }

; MIR-LABEL: name: large_gc_ptr_frame
; MIR-NOT: ADDXri %stack.0
; MIR-NOT: ADDXri %stack.1
; MIR: STRBBui {{.*}}, %stack.0.g1, 0
; MIR: STRBBui {{.*}}, %stack.1.g2, 0
; ASM-LABEL: large_gc_ptr_frame:
; ASM: ret
define void @large_gc_ptr_frame(i8 %a, i8 %b, i8 addrspace(1)* %ref) gc "cangjie" {
entry:
  %g1 = alloca %GCRec, align 8
  %g2 = alloca %GCRec, align 8
  %pad = alloca [5000 x i8], align 8
  %p0 = getelementptr inbounds [5000 x i8], [5000 x i8]* %pad, i64 0, i64 0
  call void @sink(i8* %p0)
  %f1 = getelementptr inbounds %GCRec, %GCRec* %g1, i64 0, i32 0
  %f2 = getelementptr inbounds %GCRec, %GCRec* %g2, i64 0, i32 0
  store volatile i8 %a, i8* %f1, align 1
  store volatile i8 %b, i8* %f2, align 1
  %r1 = getelementptr inbounds %GCRec, %GCRec* %g1, i64 0, i32 1
  %r2 = getelementptr inbounds %GCRec, %GCRec* %g2, i64 0, i32 1
  store volatile i8 addrspace(1)* %ref, i8 addrspace(1)** %r1, align 8
  store volatile i8 addrspace(1)* %ref, i8 addrspace(1)** %r2, align 8
  ret void
}
