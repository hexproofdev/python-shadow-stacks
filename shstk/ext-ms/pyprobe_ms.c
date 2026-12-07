/* The same extension, built by meson-python: it does not read the interpreter's recorded flags. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>

static PyObject *f(PyObject *self, PyObject *args)
{
	return PyLong_FromLong(1);
}

static PyMethodDef methods[] = { { "f", f, METH_NOARGS, "" }, { NULL, NULL, 0, NULL } };
static struct PyModuleDef def = { PyModuleDef_HEAD_INIT, "pyprobe_ms", NULL, -1, methods };

PyMODINIT_FUNC PyInit_pyprobe_ms(void)
{
	return PyModule_Create(&def);
}
