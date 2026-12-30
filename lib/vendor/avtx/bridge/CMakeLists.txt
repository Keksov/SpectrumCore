cmake_minimum_required(VERSION 3.10)
project(avtx_bridge C)

add_library(avtx_bridge STATIC
  ../tx/src/avtx_tx_core.c
  ../tx/src/avtx_tx_dct.c
  ../tx/src/avtx_tx_mdct.c
  src/avtx_bridge.c
)

if (CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
  target_compile_options(avtx_bridge PRIVATE -fno-stack-protector)
endif()

target_include_directories(avtx_bridge PUBLIC
  $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
  $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/../tx/include>
  $<INSTALL_INTERFACE:include>
)

set_target_properties(avtx_bridge PROPERTIES
  OUTPUT_NAME avtx_bridge
)

install(TARGETS avtx_bridge
  ARCHIVE DESTINATION lib
  LIBRARY DESTINATION lib
  RUNTIME DESTINATION bin)
install(FILES include/avtx_bridge.h DESTINATION include)
