idf_component_register(
    SRCS "app_main.cpp" "board/board.cpp" "protocol/protocol.cpp"
         "app/sm_protocol.cpp" "app/agent_keymap.cpp" "app/host_os_store.cpp"
         "transport/usb.cpp" "transport/ble.cpp" "transport/bonds.cpp"
    INCLUDE_DIRS "."
    PRIV_REQUIRES bt esp_adc esp_driver_gpio esp_driver_ledc esp_driver_rmt
                  esp_driver_touch_sens esp_timer esp_system esp_psram nvs_flash json usb)
target_compile_options(${COMPONENT_LIB} PRIVATE -Wall -Wextra -Werror)
target_compile_definitions(${COMPONENT_LIB} PRIVATE BASIC_VERSION="${PROJECT_VER}" SM_VERSION="${PROJECT_VER}")
