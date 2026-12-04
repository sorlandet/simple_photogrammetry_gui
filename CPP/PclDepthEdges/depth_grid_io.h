#pragma once

#include <charconv>
#include <iostream>
#include <limits>
#include <string_view>
#include <vector>

#ifdef _WIN32
#include <cstdio>
#include <fcntl.h>
#include <io.h>
#endif

inline bool parse_dimension(std::string_view text, int& value) {
    const auto result = std::from_chars(text.data(), text.data() + text.size(), value);
    return result.ec == std::errc{} && result.ptr == text.data() + text.size() && value > 1;
}

inline bool read_float_grid(std::vector<float>& values) {
    static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559);
#ifdef _WIN32
    if (_setmode(_fileno(stdin), _O_BINARY) == -1 || _setmode(_fileno(stdout), _O_BINARY) == -1) {
        return false;
    }
#endif
    const auto bytes = static_cast<std::streamsize>(values.size() * sizeof(float));
    return std::cin.read(reinterpret_cast<char*>(values.data()), bytes)
        && std::cin.peek() == std::char_traits<char>::eof();
}
