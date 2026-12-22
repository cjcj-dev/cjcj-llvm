; REQUIRES: x86-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O0 -stop-after=dwarf-eh-prepare -o - %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -stop-after=dwarf-eh-prepare -o - %s | FileCheck %s

; Resume lowering is selected by the GC strategy. A gc "cangjie" function must
; not call _Unwind_Resume, and it needs no "cangjie" string attribute. All other
; functions keep the native lowering.

declare void @may_throw()
declare void @cleanup()
declare i32 @__gxx_personality_v0(...)

; CHECK-LABEL: define void @cangjie_gc()
; CHECK: landingpad
; CHECK: call void @cleanup()
; CHECK-NOT: _Unwind_Resume
; CHECK-NEXT: unreachable
; CHECK-NEXT: }
define void @cangjie_gc() gc "cangjie" personality ptr @__gxx_personality_v0 {
entry:
  invoke void @may_throw()
          to label %done unwind label %lpad

done:
  ret void

lpad:
  %ex = landingpad { ptr, i32 }
          cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

; CHECK-LABEL: define void @no_gc()
; CHECK: landingpad
; CHECK: call void @cleanup()
; CHECK: call void @_Unwind_Resume(ptr %{{.*}})
; CHECK-NEXT: unreachable
define void @no_gc() personality ptr @__gxx_personality_v0 {
entry:
  invoke void @may_throw()
          to label %done unwind label %lpad

done:
  ret void

lpad:
  %ex = landingpad { ptr, i32 }
          cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

; CHECK-LABEL: define void @other_gc()
; CHECK: landingpad
; CHECK: call void @cleanup()
; CHECK: call void @_Unwind_Resume(ptr %{{.*}})
; CHECK-NEXT: unreachable
define void @other_gc() gc "statepoint-example" personality ptr @__gxx_personality_v0 {
entry:
  invoke void @may_throw()
          to label %done unwind label %lpad

done:
  ret void

lpad:
  %ex = landingpad { ptr, i32 }
          cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

; The string attribute alone does not select the Cangjie lowering.
; CHECK-LABEL: define void @attribute_only()
; CHECK: landingpad
; CHECK: call void @cleanup()
; CHECK: call void @_Unwind_Resume(ptr %{{.*}})
; CHECK-NEXT: unreachable
define void @attribute_only() "cangjie" personality ptr @__gxx_personality_v0 {
entry:
  invoke void @may_throw()
          to label %done unwind label %lpad

done:
  ret void

lpad:
  %ex = landingpad { ptr, i32 }
          cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}
