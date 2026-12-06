; RUN: opt -passes=cj-gcinstr-restore -verify-each -S %s | FileCheck %s

declare ptr @make_raw()
declare i32 @__gxx_personality_v0(...)

define ptr addrspace(1) @invoke_predecessor(i1 %take_invoke, i1 %choice, ptr addrspace(1) %fallback) gc "cangjie" personality ptr @__gxx_personality_v0 {
; CHECK-LABEL: define ptr addrspace(1) @invoke_predecessor(
; CHECK:       %raw = invoke ptr @make_raw()
; CHECK-NEXT:    to label %normal unwind label %unwind
; CHECK:       normal:
; CHECK:         [[BASE:%[0-9]+]] = addrspacecast ptr %raw to ptr addrspace(1)
; CHECK-NEXT:    br i1 %choice, label %merge, label %merge
; CHECK:       merge:
; CHECK:         [[PHI:%.*]] = phi ptr addrspace(1) [ [[BASE]], %normal ], [ [[BASE]], %normal ], [ %fallback, %entry ]
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) [[PHI]], ptr addrspace(1) %slot)
entry:
  br i1 %take_invoke, label %invoke, label %merge

invoke:
  %raw = invoke ptr @make_raw() to label %normal unwind label %unwind

normal:
  %managed = addrspacecast ptr %raw to ptr addrspace(1)
  br i1 %choice, label %merge, label %merge

merge:
  %slot = phi ptr addrspace(1) [ %managed, %normal ], [ %managed, %normal ], [ %fallback, %entry ]
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
  ret ptr addrspace(1) %ref

unwind:
  %exception = landingpad { ptr, i32 } cleanup
  resume { ptr, i32 } %exception
}

define ptr addrspace(1) @invoke_edge(i1 %take_invoke, ptr %fallback) gc "cangjie" personality ptr @__gxx_personality_v0 {
; CHECK-LABEL: define ptr addrspace(1) @invoke_edge(
; CHECK:       %raw = invoke ptr @make_raw()
; CHECK-NEXT:    to label %[[EDGE:[^ ]+]] unwind label %unwind
; CHECK:       [[EDGE]]:
; CHECK-NEXT:    [[BASE:%.*]] = addrspacecast ptr %raw to ptr addrspace(1)
; CHECK-NEXT:    br label %merge
; CHECK:       merge:
; CHECK:         [[PHI:%.*]] = phi ptr addrspace(1) [ [[BASE]], %[[EDGE]] ], [ {{%.*}}, %entry ]
; CHECK-NEXT:    %slot.raw = phi ptr [ %raw, %[[EDGE]] ], [ %fallback, %entry ]
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) [[PHI]], ptr addrspace(1) %slot)
entry:
  br i1 %take_invoke, label %invoke, label %merge

invoke:
  %raw = invoke ptr @make_raw() to label %merge unwind label %unwind

merge:
  %slot.raw = phi ptr [ %raw, %invoke ], [ %fallback, %entry ]
  %slot = addrspacecast ptr %slot.raw to ptr addrspace(1)
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
  ret ptr addrspace(1) %ref

unwind:
  %exception = landingpad { ptr, i32 } cleanup
  resume { ptr, i32 } %exception
}

define ptr addrspace(1) @callbr_edge(i1 %take_callbr, ptr %fallback) gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @callbr_edge(
; CHECK:       %raw = callbr ptr asm sideeffect "", "=r,!i"()
; CHECK-NEXT:    to label %[[EDGE:[^ ]+]] [label %indirect]
; CHECK:       [[EDGE]]:
; CHECK-NEXT:    [[BASE:%.*]] = addrspacecast ptr %raw to ptr addrspace(1)
; CHECK-NEXT:    br label %merge
; CHECK:       merge:
; CHECK:         [[PHI:%.*]] = phi ptr addrspace(1) [ [[BASE]], %[[EDGE]] ], [ {{%.*}}, %entry ]
; CHECK-NEXT:    %slot.raw = phi ptr [ %raw, %[[EDGE]] ], [ %fallback, %entry ]
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) [[PHI]], ptr addrspace(1) %slot)
entry:
  br i1 %take_callbr, label %callbr, label %merge

callbr:
  %raw = callbr ptr asm sideeffect "", "=r,!i"() to label %merge [label %indirect]

merge:
  %slot.raw = phi ptr [ %raw, %callbr ], [ %fallback, %entry ]
  %slot = addrspacecast ptr %slot.raw to ptr addrspace(1)
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
  ret ptr addrspace(1) %ref

indirect:
  ret ptr addrspace(1) null
}

define ptr addrspace(1) @unreachable_unwind(ptr %fallback) gc "cangjie" personality ptr @__gxx_personality_v0 {
; CHECK-LABEL: define ptr addrspace(1) @unreachable_unwind(
; CHECK:       %raw = invoke ptr @make_raw()
; CHECK-NEXT:    to label %normal unwind label %unwind
; CHECK:       unwind:
; CHECK:         [[PHI:%.*]] = phi ptr addrspace(1) [ {{%.*}}, %entry ], [ poison, %dead ]
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) [[PHI]], ptr addrspace(1) %slot)
entry:
  invoke ptr @make_raw() to label %normal unwind label %unwind

dead:
  %raw = invoke ptr @make_raw() to label %normal unwind label %unwind

normal:
  ret ptr addrspace(1) null

unwind:
  %slot.raw = phi ptr [ %fallback, %entry ], [ %raw, %dead ]
  %exception = landingpad { ptr, i32 } cleanup
  %slot = addrspacecast ptr %slot.raw to ptr addrspace(1)
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
  ret ptr addrspace(1) %ref
}
