set(OS_DIR ${CMAKE_CURRENT_LIST_DIR}/../../src/noctis)
file(GLOB OS_SRC ${OS_DIR}/*.c)

idf_component_register(
    SRCS main.c display.c hal_board.c app_test.c devcon.c ${OS_SRC}
    INCLUDE_DIRS . ${OS_DIR}
    REQUIRES nvs_flash esp_wifi esp_netif esp_event esp_timer esp_psram spi_flash driver esp_driver_gpio esp_driver_i2c
             esp_driver_ledc esp_driver_uart esp_lcd_touch)

target_compile_options(${COMPONENT_LIB} PRIVATE -Wno-format-truncation -Wno-unused-function)
