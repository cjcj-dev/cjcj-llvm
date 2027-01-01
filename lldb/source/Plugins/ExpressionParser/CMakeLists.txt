set_property(DIRECTORY PROPERTY LLDB_PLUGIN_KIND ExpressionParser)

if(LLDB_ENABLE_CANGJIE_EXPR)
  add_subdirectory(Cangjie)
endif()
add_subdirectory(Clang)
