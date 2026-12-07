from setuptools import setup, Extension

setup(name="pyprobe-st", version="0", ext_modules=[Extension("pyprobe_st", ["pyprobe_st.c"])])
