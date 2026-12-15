; RUN: opt --opaque-pointers -passes=deadargelim -S < %s | FileCheck %s
;
; Verify DeadArgumentElimination remaps both function-level and call-site
; !cj.param.layouts indices when deleting dead parameters (P0-1).

%Dead = type { i64 }
%HasRef = type { ptr addrspace(1) }
%NoRef = type { i64, i64 }

declare void @use(ptr addrspace(1), ptr addrspace(1))

; CHECK-LABEL: define internal void @callee(ptr addrspace(1) %live1, ptr addrspace(1) %live2)
; CHECK-SAME: !cj.param.layouts ![[FN_MD:[0-9]+]]
define internal void @callee(ptr addrspace(1) %dead0, ptr addrspace(1) %live1, ptr addrspace(1) %live2) !cj.param.layouts !0 {
entry:
  call void @use(ptr addrspace(1) %live1, ptr addrspace(1) %live2)
  ret void
}

; CHECK-LABEL: define internal void @all_layout_args_dead(i64 %live)
; CHECK-NOT: !cj.param.layouts
define internal void @all_layout_args_dead(ptr addrspace(1) %dead_layout, i64 %live) !cj.param.layouts !1 {
entry:
  %add = add i64 %live, 1
  %p = inttoptr i64 %add to ptr addrspace(1)
  call void @use(ptr addrspace(1) %p, ptr addrspace(1) %p)
  ret void
}

; CHECK-LABEL: define void @caller(
; CHECK: call void @callee(ptr addrspace(1) %b, ptr addrspace(1) %c), !cj.param.layouts ![[FN_MD]]
; CHECK: call void @all_layout_args_dead(i64 %x)
; CHECK-NOT: !cj.param.layouts
define void @caller(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, i64 %x) {
entry:
  call void @callee(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c), !cj.param.layouts !0
  call void @all_layout_args_dead(ptr addrspace(1) %a, i64 %x), !cj.param.layouts !1
  ret void
}

; CHECK: ![[FN_MD]] = !{i32 0, %HasRef undef, i32 1, %NoRef undef}
!0 = !{i32 0, %Dead undef, i32 1, %HasRef undef, i32 2, %NoRef undef}
!1 = !{i32 0, %Dead undef}
