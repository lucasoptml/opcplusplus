#ifndef OPCPP_CHECKED_ACCESS_HPP
#define OPCPP_CHECKED_ACCESS_HPP

#ifdef OPCPP_DISABLE_ACCESS_CHECKS
    #define OPCPP_ACCESS(value) (value)
#else
    #include <source_location>
    #include <stdexcept>
    #include <string>
    #include <utility>

    namespace opcpp {
        struct AccessError : std::logic_error {
            const char* expression;
            std::source_location where;

            AccessError(const char* text, std::source_location location)
                : std::logic_error(std::string(location.file_name()) + "(" +
                      std::to_string(location.line()) + "): invalid access through " + text),
                  expression(text), where(location) {}
        };

        [[noreturn]] inline void RaiseAccessError(const char* expression, std::source_location where) {
            AccessError error(expression, where);
#ifdef OPCPP_ON_ACCESS_ERROR
            OPCPP_ON_ACCESS_ERROR(error);
#endif
            throw error;
        }

        // Preserve lvalues and return temporary handles by value.
        template<class T>
        constexpr T Access(T&& value, const char* expression,
                        std::source_location where = std::source_location::current()) {
            bool valid;
            if constexpr (requires { value.alive(); })
                valid = static_cast<bool>(value.alive());
            else
                valid = static_cast<bool>(value);

            if (!valid) RaiseAccessError(expression, where);
            return std::forward<T>(value);
        }
    }

    #define OPCPP_ACCESS(value) ::opcpp::Access((value), #value)
#endif

#endif
