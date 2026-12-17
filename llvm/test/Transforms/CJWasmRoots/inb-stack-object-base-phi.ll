; RUN: opt -passes=cj-wasm-roots,verify -S %s | FileCheck %s
; RUN: sed 's/\[ %obj.ref, %entry \], \[ %cur, %latch \]/[ %obj.ref, %entry ], [ %obj.ref, %latch ]/' %s > %t
; RUN: not opt -passes=cj-wasm-roots -disable-output %t 2>&1 | FileCheck %s --check-prefix=WRONG

target datalayout = "e-m:e-p:32:32-p1:32:32-i64:64-n32:64-S128-ni:1"
target triple = "wasm32-unknown-wasi"

; Reduced from InvocationMatcher.init in std.unittest.mock. Escape analysis
; keeps an ArrayList on the stack (%obj) and SROA leaves its address and the
; address of one of its fields as two parallel loop PHIs. On the preheader
; edge the base PHI selects the stack object (addrspacecast of the alloca); on
; the backedge it selects a reloaded reference whose field address is a
; non-inbounds GEP. The published base PHI covers the derived PHI on every
; edge: the stack object needs no heap base, the loaded object is kept by the
; base PHI. The heap edge is still checked: a base PHI that selects the stack
; object on the backedge does not keep %cur alive (WRONG).

declare ptr addrspace(1) @alloc()
declare void @use(ptr addrspace(1))
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)

define void @stack_object_base_phi(i32 %n) {
entry:
  %obj = alloca { ptr, i32, { ptr addrspace(1), i64 } }, align 8
  %slot = alloca ptr addrspace(1), align 8
  %out = alloca [24 x i8], align 8
  %obj.ref = addrspacecast ptr %obj to ptr addrspace(1)
  %obj.field = getelementptr inbounds ptr, ptr addrspace(1) %obj.ref, i32 2
  store ptr addrspace(1) %obj.ref, ptr %slot, align 8
  br label %loop

latch:
  %cur = load ptr addrspace(1), ptr %slot, align 8
  %cur.field = getelementptr ptr, ptr addrspace(1) %cur, i32 2
  br label %loop

loop:
  %base = phi ptr addrspace(1) [ %obj.ref, %entry ], [ %cur, %latch ]
  %field = phi ptr addrspace(1) [ %obj.field, %entry ], [ %cur.field, %latch ]
  %i = phi i32 [ 0, %entry ], [ %i.next, %latch ]
  call void @llvm.cj.gcread.struct.i64(ptr %out, ptr addrspace(1) %base, ptr addrspace(1) %field, i64 24)
  %new = call ptr addrspace(1) @alloc()
  store ptr addrspace(1) %new, ptr %slot, align 8
  %i.next = add i32 %i, 1
  %more = icmp slt i32 %i.next, %n
  br i1 %more, label %latch, label %exit

exit:
  ret void
}

; Same edges, but only the derived PHI is live across the call: the existing
; base PHI is found and published although it is not live itself.
define void @stack_object_unpublished_base_phi(i32 %n) {
entry:
  %obj = alloca { ptr, i32, { ptr addrspace(1), i64 } }, align 8
  %slot = alloca ptr addrspace(1), align 8
  %obj.ref = addrspacecast ptr %obj to ptr addrspace(1)
  %obj.field = getelementptr inbounds ptr, ptr addrspace(1) %obj.ref, i32 2
  store ptr addrspace(1) %obj.ref, ptr %slot, align 8
  br label %loop

latch:
  %cur = load ptr addrspace(1), ptr %slot, align 8
  %cur.field = getelementptr ptr, ptr addrspace(1) %cur, i32 2
  br label %loop

loop:
  %base = phi ptr addrspace(1) [ %obj.ref, %entry ], [ %cur, %latch ]
  %field = phi ptr addrspace(1) [ %obj.field, %entry ], [ %cur.field, %latch ]
  %i = phi i32 [ 0, %entry ], [ %i.next, %latch ]
  %new = call ptr addrspace(1) @alloc()
  call void @use(ptr addrspace(1) %field)
  store ptr addrspace(1) %new, ptr %slot, align 8
  %i.next = add i32 %i, 1
  %more = icmp slt i32 %i.next, %n
  br i1 %more, label %latch, label %exit

exit:
  ret void
}

; CHECK-LABEL: define void @stack_object_base_phi(
; CHECK: loop:
; CHECK: %base = phi ptr addrspace(1) [ %obj.ref, %entry ], [ %cur, %latch ]
; CHECK: %field = phi ptr addrspace(1) [ %obj.field, %entry ], [ %cur.field, %latch ]
; CHECK: store ptr addrspace(1) %base, ptr
; CHECK: store ptr addrspace(1) %field, ptr
; CHECK: store i32 2, ptr
; CHECK-NEXT: call void @llvm.cj.gcread.struct.i64(ptr %out, ptr addrspace(1) %base, ptr addrspace(1) %field, i64 24)

; WRONG: unsupported WASI root publication in stack_object_base_phi: merged derived reference field has a non-inbounds or inttoptr incoming whose base is not live (I-INB)

; CHECK-LABEL: define void @stack_object_unpublished_base_phi(
; CHECK: loop:
; CHECK: %base = phi ptr addrspace(1) [ %obj.ref, %entry ], [ %cur, %latch ]
; CHECK-NEXT: %field = phi ptr addrspace(1) [ %obj.field, %entry ], [ %cur.field, %latch ]
; CHECK: store ptr addrspace(1) %base, ptr
; CHECK: store ptr addrspace(1) %field, ptr
; CHECK: store i32 2, ptr
; CHECK-NEXT: %new = call ptr addrspace(1) @alloc()
