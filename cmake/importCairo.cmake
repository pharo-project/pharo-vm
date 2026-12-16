if (BUILD_BUNDLE)
  # Cairo does not support building on CMake
  add_third_party_dependency("pixman-0.46.4-20261215")
  add_third_party_dependency("cairo-1.18.6-20261215")
  add_third_party_dependency("libpng-1.6.59-20261215")
endif()
