; REQUIRES: aarch64-registered-target
; RUN: opt -mtriple=x86_64-unknown-linux-gnu -passes=cj-runtime-lowering,cj-rewrite-statepoint %s -o %t.x86.bc
; RUN: llc -cangjie-pipeline -verify-machineinstrs %t.x86.bc -o - | FileCheck %s --check-prefixes=X86,MAP
; RUN: opt -mtriple=aarch64-unknown-linux-gnu -passes=cj-runtime-lowering,cj-rewrite-statepoint %s -o %t.a64.bc
; RUN: llc -cangjie-pipeline -verify-machineinstrs %t.a64.bc -o - | FileCheck %s --check-prefixes=A64,MAP

; Check that the exact return PC of each native stub call has a root slot.
; The first call also verifies that wrapping strlen preserves NoFP eligibility.

declare i64 @strlen(i8*) "cj2c"
declare i64 @read(i32, i8*, i64) "cj2c"
declare void @free(i8*) "cj2c"

; MAP-LABEL: foreign_libc:
; MAP: strlen.CJStubGV
; X86: callq CJ_MCC_C2NStubNoFP{{(@PLT)?$}}
; A64: bl CJ_MCC_C2NStub{{$}}
; MAP-NEXT: [[STRLEN:\.Ltmp[0-9]+]]:
; MAP: read.CJStubGV
; X86: callq CJ_MCC_C2NStubNoFP{{(@PLT)?$}}
; A64: bl CJ_MCC_C2NStub{{$}}
; MAP-NEXT: [[READ:\.Ltmp[0-9]+]]:
; MAP: free.CJStubGV
; X86: callq CJ_MCC_C2NStubNoFP{{(@PLT)?$}}
; A64: bl CJ_MCC_C2NStub{{$}}
; MAP-NEXT: [[FREE:\.Ltmp[0-9]+]]:

; MAP-LABEL: .Lstack_map.foreign_libc:
; MAP: #StackMapItem nums:4
; MAP: {{\.(long|word)}} [[STRLEN]]-foreign_libc
; MAP-NEXT: {{.*}}SlotIdx: {{[0-9]+}},
; MAP: {{\.(long|word)}} [[READ]]-foreign_libc
; MAP-NEXT: {{.*}}SlotIdx: {{[0-9]+}},
; MAP: {{\.(long|word)}} [[FREE]]-foreign_libc
; MAP-NEXT: {{.*}}SlotIdx: {{[0-9]+}},

define i8 addrspace(1)* @foreign_libc(i8* %buf, i8 addrspace(1)* %root) gc "cangjie" {
  call i64 @strlen(i8* %buf)
  call i64 @read(i32 0, i8* %buf, i64 1)
  call void @free(i8* %buf)
  ret i8 addrspace(1)* %root
}
