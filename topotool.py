import argparse as ap
import sys 
import math

#This function is AI generated. Originally our code run using math.dist but python 3.5 is way to old and it is already way too late :)
def distance(p, q):
    return math.sqrt(sum((px - qx) ** 2 for px, qx in zip(p, q)))

def getCoords(node,n):
    j = node//n
    i = node%n
    return (j,i)

def getID(node,n):
    return node[0]*n+node[1]

def getPairs(node, n, s):
    r = math.floor(s)
    nbrs = []
    if isinstance(node,tuple):
        t = node
    else:
        t = getCoords(node,n) 

    for k in range(t[0]-r,t[0]+r+1):
        if k<0 or k>n-1:
            continue
        for l in range(t[1]-r,t[1]+r+1):
            if l<0 or l>n-1 or (k,l) == t:
                continue
            dist = distance([k,l],[t[0],t[1]])
            if dist<=s:
                nbrs.append(str(node)+" "+str(getID((k,l),n))+" -50.0\n")
    return nbrs

def getList(n,s):  
    start = 0
    list = []
    for m in range(start,n*n):
        nbrs = getPairs(m,n,s)
        list.extend(nbrs)
    return list

def toFile(fn,list):
    with open(fn,"w") as f:
        f.writelines(list)

def main(n,s,fn):
    toFile(fn,getList(n,s))

parser = ap.ArgumentParser(description = "Helper tool for topology creation using python 3.5...")
parser.add_argument("-d",type = int, default = 4, help="Integer number representing the grid size. Resulting grid will be a DxD matrix.")
parser.add_argument("-r",type = float, default = 1, help="Floating point number representing the sensor range. Neighboring Nodes will be determined taking this into account.")
parser.add_argument("-f",type = str, default = "topology.txt", help="Path to the output file.")

args = parser.parse_args()

diag = args.d
if diag < 1:
    print("Grid size must be greater than or equal to 1")
    sys.exit(-1)

srange = args.r
if srange < 1:
    print("Range must be greater than or equal to 1")
    sys.exit(-1)

fn = args.f

main(diag,srange,fn)